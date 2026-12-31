import SwiftUI

/// Hides something until whoever is looking has shown that this is their device.
struct Locked<Content: View>: View {
    @ViewBuilder let content: Content
    private let lock = PinionLock.shared

    var body: some View {
        if !lock.isOn || lock.isOpen {
            content
        } else {
            ContentUnavailableView {
                Label("Locked", systemImage: "lock.fill")
            } description: {
                Text("Your certificates and backups are behind \(lock.name).")
            } actions: {
                Button { Task { await lock.unlock() } } label: { Text("Unlock").foregroundStyle(Color.onPinion) }.buttonStyle(.borderedProminent)
            }
            .task { await lock.unlock() }
        }
    }
}
