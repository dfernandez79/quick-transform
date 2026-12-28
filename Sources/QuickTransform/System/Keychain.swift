import Foundation
import Security

/// The keys live in the Keychain only, never in config.json (design §7.2).
enum Keychain {
    static let service = "com.diegoux.quicktransform"
    static let openRouterAccount = "openrouter-api-key"

    /// OpenAI has one for each base URL: `OpenAIServer.keychainAccount`.
    static func read(account: String = openRouterAccount) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    static var hasOpenRouterKey: Bool { read() != nil }

    @discardableResult
    static func save(_ value: String, account: String = openRouterAccount) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return true }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete(account: String = openRouterAccount) {
        save("", account: account)
    }
}
