#if canImport(Network)
import Foundation
import Network
import PinionArchive
import PinionSigner
import Security

/// Hands a signed app to iOS over the device's own loopback network. Nothing else can connect to it.
public final class InstallServer: @unchecked Sendable {
    public enum Event: Sendable {
        case askedForManifest
        case sending(fraction: Double)
        case sent
        case failed(String)
    }

    /// Opening this asks iOS to install the app.
    public private(set) var installLink: URL!

    private let queue = DispatchQueue(label: "pinion.install")
    private let secure: LoopbackListener
    private let plain: LoopbackListener?

    /// - Parameters:
    ///   - encrypted: Sends the app over TLS as well as the manifest. It's slower, and stays on the device either way.
    public init(app: SignedApp, identity: SecIdentity, encrypted: Bool, onEvent: @escaping @Sendable (Event) -> Void) async throws {
        let package = try StoredPackage(folder: app.folder, digests: app.digests)
        // Other apps can reach the loopback network too, so the address is one they can't guess.
        let token = UUID().uuidString.lowercased()
        let manifest = Locked<Data>(Data())

        let handler: @Sendable (HTTPRequest) -> HTTPResponse = { request in
            guard request.method == "GET" || request.method == "HEAD" else { return .notFound }
            switch request.path {
            case "/\(token)/manifest.plist":
                onEvent(.askedForManifest)
                return .data(manifest.withLock { $0 }, type: "text/xml", for: request)
            case "/\(token)/app.ipa":
                return .package(package, for: request)
            default:
                return .notFound
            }
        }
        let progress: @Sendable (LoopbackListener.Progress) -> Void = { step in
            switch step {
            case .sent(let end) where end == package.size: onEvent(.sent)
            case .sent(let end): onEvent(.sending(fraction: Double(end) / Double(package.size)))
            case .failed(let message): onEvent(.failed(message))
            }
        }

        secure = try await LoopbackListener(tls: identity, queue: queue, progress: progress, handler: handler)
        plain = encrypted ? nil : try await LoopbackListener(tls: nil, queue: queue, progress: progress, handler: handler)
        let base = URL(string: "https://\(LocalAuthority.host):\(secure.port)/\(token)/")!
        let source = plain.map { URL(string: "http://127.0.0.1:\($0.port)/\(token)/")! } ?? base
        let contents = try InstallManifest.make(for: app, package: source.appendingPathComponent("app.ipa"))
        manifest.withLock { $0 = contents }
        installLink = InstallManifest.link(to: base.appendingPathComponent("manifest.plist"))
    }

    public func stop() {
        secure.stop()
        plain?.stop()
    }

    deinit { stop() }
}

/// Offers the local certificate to Safari, as an app can't install one itself.
public final class CertificateServer: Sendable {
    public let link: URL
    private let listener: LoopbackListener

    public init(certificate: Data) async throws {
        listener = try await LoopbackListener(tls: nil, queue: DispatchQueue(label: "pinion.certificate"), progress: { _ in }) {
            $0.path == "/Pinion.cer" ? .data(certificate, type: "application/x-x509-ca-cert", for: $0) : .notFound
        }
        link = URL(string: "http://127.0.0.1:\(listener.port)/Pinion.cer")!
    }

    public func stop() { listener.stop() }
    deinit { stop() }
}

/// A web server that's only as big as it needs to be.
final class LoopbackListener: Sendable {
    enum Progress: Sendable {
        case sent(upTo: Int)
        case failed(String)
    }

    let port: UInt16
    private let listener: NWListener

    init(
        tls identity: SecIdentity?,
        queue: DispatchQueue,
        progress: @escaping @Sendable (Progress) -> Void,
        handler: @escaping @Sendable (HTTPRequest) -> HTTPResponse
    ) async throws {
        let parameters: NWParameters
        if let identity {
            let options = NWProtocolTLS.Options()
            guard let local = sec_identity_create(identity) else {
                throw SigningError("The local certificate couldn't be used.")
            }
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, local)
            sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
            parameters = NWParameters(tls: options)
        } else {
            parameters = .tcp
        }
        // Only this device can reach this address. The system picks the port.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)

        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            Self.receive(connection, Data(), progress, handler)
        }
        port = try await withCheckedThrowingContinuation { continuation in
            let waiting = Locked<CheckedContinuation<UInt16, any Error>?>(continuation)
            @Sendable func finish(_ result: Result<UInt16, any Error>) {
                waiting.withLock { value in
                    value?.resume(with: result)
                    value = nil
                }
            }
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: finish(.success(listener?.port?.rawValue ?? 0))
                case .failed(let error), .waiting(let error): finish(.failure(error))
                case .cancelled: finish(.failure(CancellationError()))
                default: break
                }
            }
            listener.start(queue: queue)
        }
        self.listener = listener
    }

    func stop() { listener.cancel() }

    private static func receive(
        _ connection: NWConnection, _ received: Data,
        _ progress: @escaping @Sendable (Progress) -> Void, _ handler: @escaping @Sendable (HTTPRequest) -> HTTPResponse
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, error in
            let all = received + (data ?? Data())
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                guard let request = HTTPRequest(head: all[..<end.lowerBound]) else { return connection.cancel() }
                send(handler(request), on: connection, progress)
            } else if error != nil || isComplete || all.count > 65536 {
                connection.cancel()
            } else {
                receive(connection, all, progress, handler)
            }
        }
    }

    private static func send(_ response: HTTPResponse, on connection: NWConnection, _ progress: @escaping @Sendable (Progress) -> Void) {
        switch response.body {
        case .data(let data):
            connection.send(content: response.head + data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                connection.cancel()
            })
        case .package(let package, let range):
            connection.send(content: response.head, completion: .contentProcessed { error in
                guard error == nil else { return connection.cancel() }
                sendPart(of: package, range, on: connection, progress)
            })
        }
    }

    /// Each part is only read once the last one has gone, so a big app doesn't fill the memory.
    private static func sendPart(of package: StoredPackage, _ range: Range<Int>, on connection: NWConnection, _ progress: @escaping @Sendable (Progress) -> Void) {
        do {
            let data = try package.read(at: range.lowerBound, count: min(range.count, 1 << 20))
            let next = range.lowerBound + data.count
            let isLast = next == range.upperBound
            // Every part counts as complete: the last one would otherwise wait forever for the ones before it.
            connection.send(
                content: data, contentContext: isLast ? .finalMessage : .defaultMessage, isComplete: true,
                completion: .contentProcessed { error in
                    if let error {
                        progress(.failed(error.localizedDescription))
                        return connection.cancel()
                    }
                    progress(.sent(upTo: next))
                    if isLast { connection.cancel() } else { sendPart(of: package, next..<range.upperBound, on: connection, progress) }
                }
            )
        } catch {
            progress(.failed(error.localizedDescription))
            connection.cancel()
        }
    }
}
#endif
