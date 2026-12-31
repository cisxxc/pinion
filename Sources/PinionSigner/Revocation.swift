#if canImport(Security)
import Foundation
import Security

/// Whether Apple still stands by a certificate.
public enum Revocation: Sendable {
    case valid, revoked
    /// There was no answer, which says nothing either way.
    case unknown
}

extension KeychainIdentity {
    /// Asks Apple. This waits for the network, so it's not for the main thread.
    public func revocation() -> Revocation {
        let certificates = ([certificate] + chain).compactMap { SecCertificateCreateWithData(nil, $0.der as CFData) }
        guard let policy = SecPolicyCreateRevocation(kSecRevocationUseAnyAvailableMethod | kSecRevocationRequirePositiveResponse) else { return .unknown }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(certificates as CFArray, [SecPolicyCreateBasicX509(), policy] as CFArray, &trust) == errSecSuccess, let trust else { return .unknown }
        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) { return .valid }
        if let error, CFErrorGetCode(error) == Int(errSecCertificateRevoked) { return .revoked }
        // Certificates for signing have parts that the general rules don't know, which is no reason to worry.
        let details = SecTrustCopyResult(trust) as? [String: Any] ?? [:]
        if details[kSecTrustRevocationReason as String] != nil { return .revoked }
        return details[kSecTrustRevocationChecked as String] as? Bool == true ? .valid : .unknown
    }
}
#endif
