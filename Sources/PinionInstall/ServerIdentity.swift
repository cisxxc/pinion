#if os(iOS)
import CryptoKit
import Foundation
import PinionSigner
import Security

extension LocalAuthority {
    /// A server certificate in the form the Network framework needs, which only the keychain can make.
    public func makeServerIdentity() throws -> SecIdentity {
        let label = "Pinion Local Server"
        for kind in [kSecClassCertificate, kSecClassKey, kSecClassIdentity] {
            SecItemDelete([kSecClass: kind, kSecAttrLabel: label] as CFDictionary)
        }

        let issued = try issueServerCertificate()
        var error: Unmanaged<CFError>?
        guard
            let certificate = SecCertificateCreateWithData(nil, issued.certificate as CFData),
            let key = SecKeyCreateWithData(issued.key.x963Representation as CFData, [
                kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
                kSecAttrKeyClass: kSecAttrKeyClassPrivate,
            ] as CFDictionary, &error)
        else {
            throw SigningError("The local certificate couldn't be made.")
        }
        for (kind, item) in [(kSecClassKey, key as Any), (kSecClassCertificate, certificate as Any)] {
            try Self.check(SecItemAdd([
                kSecClass: kind,
                kSecValueRef: item,
                kSecAttrLabel: label,
                kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            ] as CFDictionary, nil))
        }

        var result: CFTypeRef?
        try Self.check(SecItemCopyMatching([
            kSecClass: kSecClassIdentity,
            kSecAttrLabel: label,
            kSecReturnRef: true,
        ] as CFDictionary, &result))
        return result as! SecIdentity
    }

    /// Whether the certificate has been installed and switched on in Settings.
    public func isTrusted() throws -> Bool {
        let issued = try issueServerCertificate()
        guard
            let server = SecCertificateCreateWithData(nil, issued.certificate as CFData),
            let root = SecCertificateCreateWithData(nil, certificate as CFData)
        else { return false }
        var trust: SecTrust?
        let policy = SecPolicyCreateSSL(true, Self.host as CFString)
        guard SecTrustCreateWithCertificates([server, root] as CFArray, policy, &trust) == errSecSuccess, let trust else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    private static func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else {
            throw SigningError("The keychain refused the local certificate: \(SecCopyErrorMessageString(status, nil) as String? ?? "\(status)")")
        }
    }
}
#endif
