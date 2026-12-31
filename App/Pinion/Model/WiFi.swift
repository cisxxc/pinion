import Network
import Synchronization
import UIKit

/// iOS only answers Pinion the way it answers a Mac while it's on Wi-Fi. Over mobile data it doesn't, even though the VPN is on.
enum WiFi {
    private static let isThere = Mutex<Bool?>(nil)
    /// Only looks at Wi-Fi itself, so it makes no difference to it that there's a VPN.
    private static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { path in isThere.withLock { $0 = path.status == .satisfied } }
        monitor.start(queue: DispatchQueue(label: "Pinion.wifi"))
        return monitor
    }()

    static func watch() { _ = monitor }

    /// Not if it isn't known yet, as nobody should be kept from trying for that.
    static var isMissing: Bool {
        watch()
        return isThere.withLock { $0 } == false
    }

    @MainActor private static var isAsking = false

    /// Says so if there's no Wi-Fi, before anything has been signed or used up for nothing.
    /// - Returns: Whether to go on.
    @MainActor static func confirm() async -> Bool { isMissing ? await ask() : true }

    /// Over whatever is open, which SwiftUI's own alerts can't do from here.
    @MainActor static func ask() async -> Bool {
        guard !isAsking else { return false }
        isAsking = true
        defer { isAsking = false }
        // A menu or a question that was just answered is still on its way out.
        var top = front
        for _ in 0..<15 where top == nil || top is UIAlertController || top?.isBeingDismissed == true || top?.isBeingPresented == true {
            try? await Task.sleep(for: .milliseconds(100))
            top = front
        }
        guard let top, !(top is UIAlertController) else { return true }

        final class Answer { var goesOn: Bool? }
        let answer = Answer()
        let alert = UIAlertController(
            title: String(localized: "Connect to Wi-Fi First"),
            message: String(localized: "Over mobile data, Pinion can’t reach this iPhone, even with the VPN on. Wi-Fi is needed to pair, and to install, renew or remove apps with a free Apple Account."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel) { _ in answer.goesOn = false })
        alert.addAction(UIAlertAction(title: String(localized: "Try Anyway"), style: .default) { _ in answer.goesOn = true })
        top.present(alert, animated: true)
        // It can also go away without an answer, along with what it was on top of.
        repeat { try? await Task.sleep(for: .milliseconds(100)) } while answer.goesOn == nil && alert.presentingViewController != nil
        if answer.goesOn == nil { try? await Task.sleep(for: .milliseconds(400)) }
        return answer.goesOn ?? false
    }

    @MainActor private static var front: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
