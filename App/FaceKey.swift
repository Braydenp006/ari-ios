import Foundation
import LocalAuthentication
import Security

/// The key that approves things. It lives in the iPhone's security chip, can't be copied out, and only signs after Face ID.
/// Adding a new face to the phone disables it, and then the phone has to be paired again.
enum FaceKey {
    private static let tag = Data("ari.approve".utf8)

    /// Makes a new key and returns its public half.
    static func create() throws -> Data {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &error) else {
            throw problem(error)
        }
        SecItemDelete([kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag] as CFDictionary)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true, kSecAttrApplicationTag as String: tag, kSecAttrAccessControl as String: access] as [String: Any],
        ]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error), let publicKey = SecKeyCopyPublicKey(key),
              let data = SecKeyCopyExternalRepresentation(publicKey, &error) else { throw problem(error) }
        return data as Data
    }

    /// Shows Face ID, then signs. Off the main thread, because it waits for the answer.
    static func sign(_ data: Data, reason: String) async throws -> Data {
        try await Task.detached {
            let context = LAContext()
            context.localizedReason = reason
            let query: [String: Any] = [
                kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag, kSecReturnRef as String: true,
                kSecUseAuthenticationContext as String: context,
            ]
            var found: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &found)
            guard status == errSecSuccess, let found else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
            let key = found as! SecKey   // the query only returns keys
            var error: Unmanaged<CFError>?
            guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, data as CFData, &error) else { throw problem(error) }
            return signature as Data
        }.value
    }

    private static func problem(_ error: Unmanaged<CFError>?) -> Error {
        error?.takeRetainedValue() ?? NSError(domain: NSOSStatusErrorDomain, code: Int(errSecParam))
    }
}
