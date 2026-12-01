import Foundation
import Security

/// Finds the AssemblyAI key without ever writing it to the project or to the preferences:
/// the environment first, then the macOS Keychain, then a key file whose path is in the preferences.
enum KeyStore {
    private static let service = "app.bulles.assemblyai"
    private static let account = "api-key"

    static func key() -> String? {
        if let key = clean(ProcessInfo.processInfo.environment["ASSEMBLYAI_API_KEY"]) { return key }
        if let key = readKeychain() { return key }
        if let path = UserDefaults.standard.string(forKey: "assemblyKeyFile") {
            return clean(try? String(contentsOfFile: path, encoding: .utf8))
        }
        return nil
    }

    @discardableResult
    static func save(_ key: String) -> Bool {
        guard let data = clean(key)?.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var item = query
        item[kSecValueData as String] = data
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func readKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return clean(String(data: data, encoding: .utf8))
    }

    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
