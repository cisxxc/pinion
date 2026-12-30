import Foundation
import PinionArchive
import PinionSigner
#if os(Linux)
import _CryptoExtras
#endif

// A tool for testing the signer on a computer. The app doesn't use it.

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("pinion: \(message)\n".utf8))
    exit(1)
}

let usage = """
    usage: pinion sign --ipa <in.ipa> --p12 <file> --profile <file> --out <out.ipa> [--bundle-id <id>]
                       [--mods <file,file,…>] [--hooks <ElleKit.zip>]

    The password for the .p12 is asked for, or read from PINION_PASSWORD.
    """

var arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.first == "sign" else { fail(usage) }
arguments.removeFirst()
var options: [String: String] = [:]
while arguments.count >= 2, arguments[0].hasPrefix("--") {
    options[String(arguments[0].dropFirst(2))] = arguments[1]
    arguments.removeFirst(2)
}
guard arguments.isEmpty else { fail(usage) }

@MainActor func file(_ name: String) -> URL {
    guard let path = options[name] else { fail("--\(name) is missing\n\(usage)") }
    return URL(fileURLWithPath: path)
}

#if os(Linux)
/// Linux can't open .p12 files, so tests there use a PEM file with the key, the certificate and its issuers.
struct FileIdentity: SigningIdentity {
    let certificate: Certificate
    let chain: [Certificate]
    private let key: _RSA.Signing.PrivateKey

    init(pem: String) throws {
        func blocks(_ kind: String) -> [String] {
            pem.components(separatedBy: "-----BEGIN \(kind)-----").dropFirst().map {
                $0.components(separatedBy: "-----END")[0].filter { !$0.isWhitespace }
            }
        }
        let certificates = try blocks("CERTIFICATE").map { try Certificate(der: Data(base64Encoded: $0) ?? Data()) }
        guard let first = certificates.first, let text = blocks("PRIVATE KEY").first, let der = Data(base64Encoded: text) else {
            throw SigningError("The PEM file needs a key and a certificate.")
        }
        key = try _RSA.Signing.PrivateKey(derRepresentation: der)
        certificate = first
        chain = Array(certificates.dropFirst())
    }

    func signature(for message: Data) throws -> Data {
        try key.signature(for: message, padding: .insecurePKCS1v1_5).rawRepresentation
    }
}
#endif

do {
    let ipa = file("ipa"), out = file("out")
    let profile = try ProvisioningProfile(data: Data(contentsOf: file("profile")))
    #if os(Linux)
    let identity = try FileIdentity(pem: String(contentsOf: file("p12"), encoding: .utf8))
    #else
    let password = ProcessInfo.processInfo.environment["PINION_PASSWORD"]
        ?? getpass("Password for the .p12: ").map { String(cString: $0) } ?? ""
    let identity = try KeychainIdentity(p12: Data(contentsOf: file("p12")), password: password)
    #endif

    let work = FileManager.default.temporaryDirectory.appendingPathComponent("pinion-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: work) }
    let mods = try (options["mods"] ?? "").split(separator: ",").enumerated().map { index, path in
        try Mod(importing: URL(fileURLWithPath: String(path)), into: work.appendingPathComponent("mod\(index)"))
    }
    let app = try AppSigner(identity: identity, profile: profile).sign(
        ipa: ipa, in: work.appendingPathComponent("app"), options: .init(bundleID: options["bundle-id"]),
        mods: mods, hooks: options["hooks"].map { URL(fileURLWithPath: $0) }
    )
    let clock = ContinuousClock()
    let packaging = try clock.measure { try StoredPackage(folder: app.folder, digests: app.digests).write(to: out) }

    print("\(app.name) \(app.version) (\(app.bundleID))")
    print("Signed with \(identity.certificate.commonName), \(profile.kind.rawValue) profile \"\(profile.name)\"")
    for mod in mods { print("With \(mod.contents.name): \(mod.contents.items.map(\.name).joined(separator: ", "))") }
    for problem in Mod.problems(with: mods.map(\.contents), bundleID: app.bundleID) { print("Note: \(problem)") }
    for timing in app.timings + [.init(step: "Write IPA", seconds: packaging.seconds)] {
        print("\(timing.step): \(String(format: "%.3f", timing.seconds)) s")
    }
} catch {
    fail(error.localizedDescription)
}
