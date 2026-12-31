import Foundation
import PinionCore

/// The part that's written in Rust. It takes and gives JSON, and each call blocks until it's done.
enum Core {
    typealias Call = @Sendable (UnsafePointer<CChar>, UnsafeMutableRawPointer) -> UnsafeMutablePointer<CChar>?

    struct Problem: LocalizedError, Decodable {
        var kind: String
        var message: String
        var code: Int?

        var errorDescription: String? {
            switch kind {
            case "unreachable" where WiFi.isMissing, "refused" where WiFi.isMissing: String(localized: "Connect to Wi-Fi and try again. Over mobile data, Pinion can’t reach this iPhone, even with the VPN on.")
            case "unreachable": String(localized: "This iPhone can’t reach itself. Turn on the VPN from Reaching This iPhone, and try again.")
            case "refused": String(localized: "This iPhone doesn’t answer. Check that Developer Mode is on, then restart it and try again.")
            case "notPaired": String(localized: "The pairing isn’t valid any more. Pair again in Settings › Apple Account.")
            case "signedOut": String(localized: "Apple wants you to sign in again. Go to Settings › Apple Account.")
            case "noTeam": String(localized: "This account can’t make certificates yet. Sign in at developer.apple.com once, accept the agreement, and try again.")
            case "tooManyCertificates": String(localized: "Apple only allows a few certificates at once, and this account has all of them. Replace one in Settings › Apple Account.")
            case "tooManyAppIDs": String(localized: "This account has used up its ten app IDs for this week. Apps you’ve signed before still work, and new ones can be added again in a few days.")
            case "cancelled": String(localized: "It was stopped.")
            case "install" where message.contains("maximum number"): String(localized: "This iPhone already has three apps from a free account. Remove one, or put this one in LiveContainer.")
            case "install" where message.contains("ApplicationVerificationFailed"): String(localized: "iOS doesn’t accept the signature. Trust your account in Settings › General › VPN & Device Management, and try again. (\(message))")
            case "auth" where [-20101, -20970, -22406].contains(code): String(localized: "The email address or password isn’t right.")
            case "auth" where code == -20209 || code == -20751: String(localized: "This account is locked. Unlock it at iforgot.apple.com first.")
            case "renew": String(localized: "iOS didn’t take the new profile. Install the app again instead.")
            case "data": String(localized: "The app’s data couldn’t be copied. (\(message))")
            case "remove": String(localized: "iOS didn’t remove the app. (\(message))")
            case "auth", "developer": String(localized: "Apple says: \(message)")
            default: message
            }
        }
    }

    private struct Answer<Value: Decodable>: Decodable {
        var ok: Value?
        var error: Problem?
    }

    /// Hears what happens during a call, on any thread, and answers if that's asked for.
    private final class Listener: Sendable {
        let hear: @Sendable (Data) -> String?
        init(_ hear: @escaping @Sendable (Data) -> String?) { self.hear = hear }
    }

    nonisolated(unsafe) static let tell: pinion_tell = { context, text in
        guard let context, let text else { return }
        _ = Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue().hear(Data(bytes: text, count: strlen(text)))
    }

    nonisolated(unsafe) static let ask: pinion_ask = { context, text in
        guard let context, let text else { return nil }
        return Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue().hear(Data(bytes: text, count: strlen(text))).flatMap { strdup($0) }
    }

    static func run<Value: Decodable & Sendable>(_ request: some Encodable, hear: @escaping @Sendable (Data) -> String? = { _ in nil }, _ call: @escaping Call) async throws -> Value {
        let text = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        let listener = Listener(hear)
        return try await withCheckedThrowingContinuation { continuation in
            // Not one of Swift's own threads, as there are only a few, and this can take minutes.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    let context = Unmanaged.passRetained(listener)
                    defer { context.release() }
                    guard let result = text.withCString({ call($0, context.toOpaque()) }) else { throw Problem(kind: "internal", message: "No answer") }
                    defer { pinion_free(result) }
                    let answer = try JSONDecoder().decode(Answer<Value>.self, from: Data(bytes: result, count: strlen(result)))
                    if let error = answer.error { throw error }
                    guard let ok = answer.ok else { throw Problem(kind: "internal", message: "No answer") }
                    return ok
                })
            }
        }
    }

    static func cancel(_ id: String) { id.withCString { pinion_cancel($0) } }
}
