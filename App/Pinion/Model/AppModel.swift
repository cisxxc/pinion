import Foundation
import Observation
import PinionSigner

@MainActor @Observable
final class AppModel {
    let library = Library()
    let certificates = CertificateStore()
    let localCertificate = LocalCertificate()
    let installer = Installer()

    /// One at a time, so a file shared from another app can replace whatever is open.
    enum Sheet: Identifiable {
        case signing(LibraryApp)
        case newCertificate

        var id: String {
            switch self {
            case .signing(let app): app.id.uuidString
            case .newCertificate: "certificate"
            }
        }
    }

    enum Page { case library, settings }

    var page = Page.library
    var sheet: Sheet?
    var newCertificate = NewCertificate()
    var problem: String?

    var needsSetup: Bool { certificates.all.isEmpty || !localCertificate.isTrusted }

    init() {
        // Whatever was being signed when the app last closed.
        let files = FileManager.default
        for name in (try? files.contentsOfDirectory(atPath: files.temporaryDirectory.path)) ?? [] where name.hasPrefix("Signing") {
            try? files.removeItem(at: files.temporaryDirectory.appendingPathComponent(name))
        }
    }

    func addCertificate() {
        newCertificate = NewCertificate()
        sheet = .newCertificate
    }

    /// Takes any file Pinion understands, from the file picker or another app.
    func open(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "ipa":
            Task {
                do { sheet = .signing(try await library.add(url)) } catch { problem = error.localizedDescription }
            }
        case "p12", "pfx", "mobileprovision":
            do {
                try newCertificate.take(url)
                sheet = .newCertificate
            } catch {
                problem = error.localizedDescription
            }
        default:
            problem = "\(url.lastPathComponent) isn't a file Pinion can use. Choose an .ipa, .p12 or .mobileprovision file."
        }
    }
}

/// The pieces of a certificate, as they're being put together.
struct NewCertificate {
    var p12: Data?
    var p12Name: String?
    var profile: Data?
    var profileName: String?
    var password = ""

    mutating func take(_ url: URL) throws {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        switch url.pathExtension.lowercased() {
        case "p12", "pfx":
            p12 = try Data(contentsOf: url)
            p12Name = url.lastPathComponent
        case "mobileprovision":
            let data = try Data(contentsOf: url)
            profileName = try ProvisioningProfile(data: data).name
            profile = data
        default:
            throw SigningError("\(url.lastPathComponent) isn't a .p12 or .mobileprovision file.")
        }
    }
}
