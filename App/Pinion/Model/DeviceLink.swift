import AVFoundation
import Foundation
import Observation
import PinionCore
import PinionSigner
import UserNotifications

/// How Pinion reaches the iPhone it's on the way a Mac would, which is what installing with a free account takes.
@MainActor @Observable
final class DeviceLink {
    struct Pairing: Codable, Sendable {
        var pairing: String
        var key: String
        var udid: String
        var name: String
        var model: String
    }

    struct SeenApp: Codable, Sendable, Identifiable {
        var id: String
        var name: String
        var version: String
        /// Where iOS keeps what it saves.
        var container: String?
        var signer: String?
    }

    enum Status: Equatable {
        case unknown, checking, ready
        case failed(String)
    }

    enum PairingStep: Equatable {
        case waiting
        /// To be typed in where the iPhone asks for it.
        case code(String)
        case again
        case failed(String)
    }

    private(set) var pairing: Pairing?
    private(set) var pairingStep: PairingStep?
    private(set) var status = Status.unknown
    /// Everything that's installed, from the last time that Pinion could look.
    private(set) var seen: [SeenApp]?
    /// The VPN has been talking to Pinion. Another app's VPN can do as well, which Pinion can't tell until it tries.
    private(set) var isVPNOn = false
    /// How much of an app's data has been copied, while that's going on.
    private(set) var copying: Int64?
    /// What WireGuard needs, once it's been made.
    private(set) var file: URL?

    @ObservationIgnored private var service: NetService?
    @ObservationIgnored private var silence: AVAudioPlayer?
    @ObservationIgnored private var installID: String?

    private struct Keys: Codable, Sendable {
        var pinion: String
        var phone: String
    }

    init() { load() }

    func load() {
        guard pairing == nil else { return }
        pairing = Keychain.general.read("pairing").flatMap { try? JSONDecoder().decode(Pairing.self, from: $0) }
    }

    // MARK: Pairing

    private struct PairRequest: Encodable {
        var id = "pair"
        var pairing: String?
        var key: String?
    }

    private struct Event: Decodable {
        var kind: String
        var port: Int32?
        var identifier: String?
        var records: [String: String]?
        var code: String?
        var percent: Double?
        var name: String?
        var bytes: Int64?
    }

    /// Waits for someone to choose Pinion in the iPhone's settings, and shows them the code.
    func pair() async {
        guard pairingStep == nil || isPairingOver else { return }
        pairingStep = .waiting
        // So that the code can be seen while Settings is open.
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        stayAwake()
        defer {
            silence?.stop()
            silence = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            service?.stop()
            service = nil
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["pairing"])
        }
        do {
            let request = PairRequest(pairing: pairing?.pairing, key: pairing?.key)
            let new: Pairing = try await Core.run(request, hear: { [weak self] data in
                guard let event = try? JSONDecoder().decode(Event.self, from: data) else { return nil }
                Task { @MainActor in self?.handle(event) }
                return nil
            }) { pinion_pair($0, Core.tell, $1) }
            try Keychain.general.write(JSONEncoder().encode(new), "pairing")
            pairing = new
            pairingStep = nil
            status = .unknown
            notify(String(localized: "Paired"), String(localized: "Go back to Pinion to carry on."))
        } catch {
            pairingStep = (error as? Core.Problem)?.kind == "cancelled" ? nil : .failed(error.said)
        }
    }

    private var isPairingOver: Bool { if case .failed = pairingStep { true } else { false } }
    var isPairing: Bool { pairingStep != nil && !isPairingOver }

    func stopPairing() { Core.cancel("pair") }

    func forgetPairing() {
        Keychain.general.delete("pairing")
        (pairing, seen, status) = (nil, nil, .unknown)
    }

    private func handle(_ event: Event) {
        switch event.kind {
        case "listening":
            guard let port = event.port, let name = event.identifier else { return }
            self.service?.stop()
            // iOS asks about the local network here.
            let service = NetService(domain: "local.", type: "_remotepairing-pairable-host._tcp.", name: name, port: port)
            service.setTXTRecord(NetService.data(fromTXTRecord: (event.records ?? [:]).mapValues { Data($0.utf8) }))
            service.publish()
            self.service = service
        case "code":
            guard let code = event.code else { return }
            pairingStep = .code(code)
            notify(String(localized: "Pairing code: \(code)"), String(localized: "Type it in where Settings asks for it."))
        case "again":
            if isPairing { pairingStep = .again }
        default: break
        }
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound) = (title, body, .default)
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pairing", content: content, trigger: nil))
    }

    /// iOS stops apps soon after they're left, but not one that plays something. This plays nothing at all.
    private func stayAwake() {
        let rate: UInt32 = 8000, count = rate * 2
        func bytes(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func short(_ value: UInt16) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var file = Data("RIFF".utf8) + bytes(36 + count) + Data("WAVEfmt ".utf8) + bytes(16)
        file += short(1) + short(1) + bytes(rate) + bytes(rate * 2) + short(2) + short(16)
        file += Data("data".utf8) + bytes(count) + Data(count: Int(count))
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, options: .mixWithOthers)
        try? session.setActive(true)
        silence = try? AVAudioPlayer(data: file)
        silence?.numberOfLoops = -1
        silence?.play()
    }

    // MARK: The VPN

    private struct LoopbackRequest: Encodable {
        var `do`: String
        var keys: Keys?
    }

    private struct LoopbackStatus: Decodable, Sendable {
        var keys: Keys?
        var file: String?
        var isRunning: Bool
        var isConnected: Bool
    }

    /// Starts the other end of the VPN, with the same keys each time.
    #if DEBUG
    private var isPretending = false
    /// For pictures, as a simulator has nothing to pair with.
    func pretend(pairing: Pairing?, status: Status, seen: [SeenApp]?, step: PairingStep? = nil) {
        isPretending = true
        (self.pairing, self.status, self.seen, pairingStep) = (pairing, status, seen, step)
    }
    #endif

    func startLoopback() async {
        do {
            var keys = Keychain.general.read("loopback").flatMap { try? JSONDecoder().decode(Keys.self, from: $0) }
            let text = Keychain.general.read("loopbackFile")
            if keys == nil || text == nil {
                let made: LoopbackStatus = try await Core.run(LoopbackRequest(do: "create")) { request, _ in pinion_loopback(request) }
                guard let new = made.keys, let file = made.file else { return }
                try Keychain.general.write(JSONEncoder().encode(new), "loopback")
                try Keychain.general.write(Data(file.utf8), "loopbackFile")
                keys = new
            }
            let now: LoopbackStatus = try await Core.run(LoopbackRequest(do: "start", keys: keys)) { request, _ in pinion_loopback(request) }
            isVPNOn = now.isConnected
            if file == nil, let data = Keychain.general.read("loopbackFile") {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("Pinion.conf")
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                file = url
            }
        } catch {
            status = .failed(error.said)
        }
    }

    // MARK: Using it

    private struct Connection: Encodable {
        var pairing: String
        var address = "10.7.0.1"
        // Only for installing.
        var id: String?
        var path: String?
    }

    private struct Device: Decodable, Sendable {
        var udid: String?
        var version: String?
        var apps: [SeenApp]
    }

    /// Tries it, and sees what's installed while it's at it.
    func check(tries: Int = 3) async {
        guard let pairing, status != .checking else { return }
        #if DEBUG
        if isPretending { return }
        #endif
        status = .checking
        await startLoopback()
        do {
            // The VPN only notices that Pinion is there once it tries again, which is every few seconds.
            var device: Device?
            for attempt in 1...tries where device == nil {
                do {
                    device = try await Core.run(Connection(pairing: pairing.pairing)) { request, _ in pinion_device(request) }
                } catch let problem as Core.Problem where problem.kind == "unreachable" && attempt < tries {}
            }
            guard let device else { return }
            seen = device.apps
            if let udid = device.udid, udid != pairing.udid {
                var better = pairing
                better.udid = udid
                try? Keychain.general.write(JSONEncoder().encode(better), "pairing")
                self.pairing = better
            }
            status = .ready
        } catch {
            status = .failed(error.said)
        }
        await startLoopback()
    }

    /// - Parameter app: The signed app's folder.
    func install(_ app: URL, said: @escaping @MainActor (String) -> Void, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let pairing else { throw Core.Problem(kind: "notPaired", message: "") }
        await startLoopback()
        let id = UUID().uuidString
        installID = id
        defer { if installID == id { installID = nil } }
        struct Nothing: Decodable, Sendable {}
        let _: Nothing = try await Core.run(Connection(pairing: pairing.pairing, id: id, path: app.path), hear: { data in
            guard let event = try? JSONDecoder().decode(Event.self, from: data) else { return nil }
            Task { @MainActor in
                if let percent = event.percent { progress(percent / 100) }
                if let name = event.name { said(name) }
            }
            return nil
        }) { pinion_install($0, Core.tell, $1) }
        status = .ready
    }

    private struct RemoveRequest: Encodable {
        var pairing: String
        var address = "10.7.0.1"
        var app: String
    }

    /// Takes an app off this iPhone, along with its data.
    func remove(_ bundleID: String) async throws {
        guard let pairing else { throw Core.Problem(kind: "notPaired", message: "") }
        await startLoopback()
        struct Nothing: Decodable, Sendable {}
        let _: Nothing = try await Core.run(RemoveRequest(pairing: pairing.pairing, app: bundleID)) { request, _ in pinion_remove(request) }
        seen?.removeAll { $0.id == bundleID }
        status = .ready
    }

    private struct RenewRequest: Encodable {
        var pairing: String
        var address = "10.7.0.1"
        var profiles: [Data]
    }

    /// Gives the iPhone new profiles for apps that it has already.
    func renew(_ profiles: [Data]) async throws {
        guard let pairing else { throw Core.Problem(kind: "notPaired", message: "") }
        await startLoopback()
        struct Nothing: Decodable, Sendable {}
        let _: Nothing = try await Core.run(RenewRequest(pairing: pairing.pairing, profiles: profiles)) { request, _ in pinion_renew(request) }
    }

    private struct CopyRequest: Encodable {
        var pairing: String
        var address = "10.7.0.1"
        var app: String
        var folder: String
    }

    struct Copied: Decodable, Sendable {
        var files: Int
        var bytes: Int64
        /// Files that couldn't be read or written.
        var missing: [String]
    }

    /// Copies what an app has saved out of it.
    func copyOut(_ app: String, to folder: URL) async throws -> Copied { try await copy(app, folder) { pinion_save($0, Core.tell, $1) } }
    func copyIn(_ app: String, from folder: URL) async throws -> Copied { try await copy(app, folder) { pinion_put_back($0, Core.tell, $1) } }

    private struct SendRequest: Encodable {
        var pairing: String
        var address = "10.7.0.1"
        var app: String
        var file: String
    }

    /// Puts a file into an app's own folder, under `Documents/Pinion`.
    func send(_ file: URL, to app: String) async throws {
        guard let pairing else { throw Core.Problem(kind: "notPaired", message: "") }
        await startLoopback()
        copying = 0
        defer { copying = nil }
        let _: Copied = try await Core.run(SendRequest(pairing: pairing.pairing, app: app, file: file.path), hear: { [weak self] data in
            guard let bytes = (try? JSONDecoder().decode(Event.self, from: data))?.bytes else { return nil }
            Task { @MainActor in if self?.copying != nil { self?.copying = bytes } }
            return nil
        }) { pinion_send($0, Core.tell, $1) }
    }

    private func copy(_ app: String, _ folder: URL, _ call: @escaping Core.Call) async throws -> Copied {
        guard let pairing else { throw Core.Problem(kind: "notPaired", message: "") }
        await startLoopback()
        copying = 0
        defer { copying = nil }
        return try await Core.run(CopyRequest(pairing: pairing.pairing, app: app, folder: folder.path), hear: { [weak self] data in
            guard let bytes = (try? JSONDecoder().decode(Event.self, from: data))?.bytes else { return nil }
            Task { @MainActor in if self?.copying != nil { self?.copying = bytes } }
            return nil
        }, call)
    }

    func stopInstalling() {
        if let installID { Core.cancel(installID) }
        installID = nil
    }
}
