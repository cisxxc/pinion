import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Passes a link on to Pinion, which shows what it is before anything is added.
final class ShareViewController: UIViewController {
    private var hasStarted = false

    override func viewDidLoad() {
        super.viewDidLoad()
        show(.working)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        Task { await pass() }
    }

    private func pass() async {
        guard let text = await sharedText() else { return show(.nothing) }
        let handoff = Handoff(text: text)
        let isSaved = handoff.save()
        if let link = handoff.link, let application, await application.open(link, options: [:]) {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            show(isSaved ? .saved : .failed)
        }
    }

    private var application: UIApplication? {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication { return application }
            responder = current.next
        }
        return nil
    }

    private func sharedText() async -> String? {
        let providers = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            let url: URL? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: URL.self) { @Sendable url, _ in done.resume(returning: url) }
            }
            if let url, !url.isFileURL { return url.absoluteString }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let text: String? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: String.self) { @Sendable text, _ in done.resume(returning: text) }
            }
            if let text, text.contains("://") { return text }
        }
        return nil
    }

    private func show(_ state: ShareView.State) {
        for child in children {
            child.willMove(toParent: nil)
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        let host = UIHostingController(rootView: ShareView(state: state) { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}

private struct ShareView: View {
    enum State { case working, saved, nothing, failed }

    let state: State
    let close: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            switch state {
            case .working: ProgressView().controlSize(.large)
            case .saved: message("checkmark.circle", "Open Pinion to Go On", "The link is waiting for you there.")
            case .nothing: message("link", "No Link Here", "Share a link to an app, a source or a GitHub project.")
            case .failed: message("exclamationmark.triangle", "Couldn’t Open Pinion", "Copy the link, and add it on the Sources tab.")
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func message(_ image: String, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: image)
        } description: {
            Text(detail)
        } actions: {
            Button("Done", action: close).buttonStyle(.borderedProminent)
        }
        .tint(Color(red: 0.706, green: 0.588, blue: 0.863))
    }
}
