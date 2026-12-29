import Foundation
import Security

/// Keeps each account's Google refresh token in the macOS Keychain.
enum TokenStore {
    /// The bundle ID, so a test build keeps its sign-in apart from the installed app's.
    static let service = Bundle.main.bundleIdentifier ?? "dev.fred.calendar-notifier"

    private static func query(for account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    @discardableResult
    static func save(_ token: String, for account: String) -> Bool {
        delete(for: account)
        var item = query(for: account)
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func load(for account: String) -> String? {
        var item = query(for: account)
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(for account: String) {
        SecItemDelete(query(for: account) as CFDictionary)
    }
}
