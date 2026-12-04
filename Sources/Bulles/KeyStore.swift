import BullesCore
import Foundation
import Security

/// Credentials are scoped to the provider. Existing AssemblyAI key-file installs remain usable.
enum KeyStore {
    private static let account = "api-key"

    static func key(for provider: SpeechProvider = .assemblyai, allowPrompt: Bool = true) -> String? {
        if let key = clean(ProcessInfo.processInfo.environment[provider.environmentKey]) { return key }
        if let key = readKeychain(provider.rawValue, allowPrompt: allowPrompt) { return key }
        if provider == .assemblyai, let path = UserDefaults.recorder.string(forKey: "assemblyKeyFile") {
            return clean(try? String(contentsOfFile: path, encoding: .utf8))
        }
        return nil
    }

    @discardableResult
    static func save(_ key: String, for provider: SpeechProvider) -> Bool {
        save(key, service: provider.rawValue)
    }

    static var jevKey: String? {
        clean(ProcessInfo.processInfo.environment["TYPESAFE_API_KEY"]) ?? readKeychain("jev")
    }

    static func saveJev(_ key: String) -> Bool { save(key, service: "jev") }

    private static func save(_ key: String, service: String) -> Bool {
        guard let data = clean(key)?.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.bulles." + service,
            kSecAttrAccount as String: account,
        ]
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update != errSecItemNotFound { return update == errSecSuccess }
        var item = query
        item[kSecValueData as String] = data
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    private static func readKeychain(_ service: String, allowPrompt: Bool = true) -> String? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.bulles." + service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if !allowPrompt { query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return clean(String(data: data, encoding: .utf8))
    }

    private static func clean(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
