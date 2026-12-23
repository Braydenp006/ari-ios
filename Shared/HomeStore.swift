import AriKit
import Foundation
import Security

/// Keeps the pairing in the Keychain, on this phone only. Readable while locked, so a call can start from the lock screen.
enum HomeStore {
    private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "ari", kSecAttrAccount as String: "home"]

    static func load() -> Home? {
        var found: CFTypeRef?
        let query = item.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Home.self, from: data)
    }

    static func save(_ home: Home) {
        guard let data = try? JSONEncoder().encode(home) else { return }
        SecItemDelete(item as CFDictionary)
        let new = item.merging([kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        SecItemAdd(new as CFDictionary, nil)
    }
}
