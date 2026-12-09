import Foundation
import Security

/// Keeps the RetroAchievements API token in the iOS Keychain.
/// Only the token is stored: the password goes to the server once and is never kept anywhere.
enum RAKeychain {
    private static var service: String {
        return (Bundle.main.bundleIdentifier ?? "GBAEmu") + ".retroachievements"
    }

    /// Replaces whatever was stored. Returns false when the Keychain refused (the login then
    /// lasts only until the app is closed).
    @discardableResult
    static func save(user: String, token: String) -> Bool {
        clear()
        guard !user.isEmpty, !token.isEmpty, let data = token.data(using: .utf8) else { return false }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: user,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func load() -> (user: String, token: String)? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let found = item as? [String: Any],
              let user = found[kSecAttrAccount as String] as? String,
              let data = found[kSecValueData as String] as? Data,
              let token = String(data: data, encoding: .utf8),
              !user.isEmpty, !token.isEmpty else {
            return nil
        }
        return (user, token)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
