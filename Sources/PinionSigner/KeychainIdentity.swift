#if canImport(Security)
import Foundation
import Security

/// A certificate and key from a .p12 file.
public struct KeychainIdentity: SigningIdentity, @unchecked Sendable {
    public let certificate: Certificate
    public let chain: [Certificate]
    private let key: SecKey

    public init(p12: Data, password: String) throws {
        var options: [String: Any] = [kSecImportExportPassphrase as String: password]
        #if os(macOS)
        // Otherwise a Mac puts the key in the login keychain and asks about it.
        options[kSecImportToMemoryOnly as String] = true
        #endif
        var items: CFArray?
        let status = SecPKCS12Import(p12 as CFData, options as CFDictionary, &items)
        switch status {
        case errSecSuccess: break
        case errSecAuthFailed, errSecPkcs12VerifyFailure: throw SigningError("The password for the .p12 file is wrong.")
        default: throw SigningError("The .p12 file couldn't be opened: \(Self.describe(status))")
        }
        guard
            let item = (items as? [[String: Any]])?.first(where: { $0[kSecImportItemIdentity as String] != nil }),
            let reference = item[kSecImportItemIdentity as String]
        else {
            throw SigningError("The .p12 file doesn't have a certificate with its private key.")
        }
        let identity = reference as! SecIdentity

        var key: SecKey?
        var leaf: SecCertificate?
        guard
            SecIdentityCopyPrivateKey(identity, &key) == errSecSuccess, let key,
            SecIdentityCopyCertificate(identity, &leaf) == errSecSuccess, let leaf
        else {
            throw SigningError("The private key in the .p12 file can't be used.")
        }
        guard SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureMessagePKCS1v15SHA256) else {
            throw SigningError("Only RSA certificates can sign apps.")
        }
        self.key = key
        certificate = try Certificate(der: SecCertificateCopyData(leaf) as Data)
        let included = item[kSecImportItemCertChain as String] as? [SecCertificate] ?? []
        chain = try AppleCertificates.chain(for: certificate) ?? Self.lookUpChain(leaf, others: included)
    }

    public func signature(for message: Data) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, &error) else {
            throw SigningError("Couldn't sign with the certificate: \(error?.takeRetainedValue().localizedDescription ?? "unknown error")")
        }
        return signature as Data
    }

    /// For certificates from an authority that isn't built in. The system can fetch it from Apple.
    private static func lookUpChain(_ leaf: SecCertificate, others: [SecCertificate]) throws -> [Certificate] {
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates([leaf] + others as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess, let trust else {
            throw SigningError("The certificate couldn't be checked.")
        }
        _ = SecTrustEvaluateWithError(trust, nil)
        let found = (SecTrustCopyCertificateChain(trust) as? [SecCertificate] ?? []).dropFirst()
        guard !found.isEmpty else {
            throw SigningError("Couldn't find who issued the certificate. Connect to the internet and try again.")
        }
        return try found.map { try Certificate(der: SecCertificateCopyData($0) as Data) }
    }

    private static func describe(_ status: OSStatus) -> String {
        SecCopyErrorMessageString(status, nil) as String? ?? "error \(status)"
    }
}
#endif
