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
        // Certificates for signing have parts that the general rules don't know, so other complaints mean nothing here.
        var reason = error.map { $0 as any Error as NSError }
        while let current = reason {
            if current.code == Int(errSecCertificateRevoked) { return .revoked }
            reason = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return .unknown
    }
}
#endif
