import Foundation
import LocalAuthentication
import Observation

/// Keeps certificates, passwords and backups behind Face ID, for whoever turns it on.
@MainActor @Observable
final class PinionLock {
    static let shared = PinionLock()
    private static let key = "isLocked"

    private(set) var isOn = UserDefaults.standard.bool(forKey: key)
    private(set) var isOpen = false

    /// What this device has: Face ID, Touch ID or only a passcode.
    let name: String = {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        return switch context.biometryType {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        default: String(localized: "Passcode")
        }
    }()

    @discardableResult
    func unlock() async -> Bool {
        if isOpen { return true }
        isOpen = await ask()
        return isOpen
    }

    func close() { isOpen = false }

    /// Turning it off takes the same as opening it.
    func turn(on: Bool) async {
        guard on != isOn, await ask() else { return }
        isOn = on
        isOpen = true
        UserDefaults.standard.set(on, forKey: Self.key)
    }

    private func ask() async -> Bool {
        (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Get to your certificates and backups"))) ?? false
    }
}
