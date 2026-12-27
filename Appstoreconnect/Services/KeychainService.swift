import Foundation
import Security

enum KeychainService: Sendable {
    private static let service = Bundle.main.bundleIdentifier ?? "Kolisnyk9.Appstoreconnect"

    static func save(credentials: ProfileCredentials, for profileName: String) throws {
        try set(value: credentials.issuerID, key: "\(profileName).issuerID")
        try set(value: credentials.keyID, key: "\(profileName).keyID")
        try set(value: credentials.privateKey, key: "\(profileName).privateKey")
    }

    static func loadCredentials(for profileName: String) -> ProfileCredentials? {
        guard
            let issuerID = get(key: "\(profileName).issuerID"),
            let keyID = get(key: "\(profileName).keyID"),
            let privateKey = get(key: "\(profileName).privateKey")
        else { return nil }
        return ProfileCredentials(issuerID: issuerID, keyID: keyID, privateKey: privateKey)
    }

    static func deleteCredentials(for profileName: String) {
        delete(key: "\(profileName).issuerID")
        delete(key: "\(profileName).keyID")
        delete(key: "\(profileName).privateKey")
    }

    // MARK: - Gemini API Key

    private static let geminiKeyAccount = "settings.geminiAPIKey"

    static func saveGeminiKey(_ key: String) throws {
        try set(value: key, key: geminiKeyAccount)
    }

    static func loadGeminiKey() -> String? {
        get(key: geminiKeyAccount)
    }

    static func deleteGeminiKey() {
        delete(key: geminiKeyAccount)
    }

    // MARK: - Private

    private static func set(value: String, key: String) throws {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)

        var addQuery = query
        addQuery[kSecValueData as String] = data
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unhandled(status: status)
        }
    }

    private static func get(key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func delete(key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum KeychainError: Error, LocalizedError {
    case unhandled(status: OSStatus)

    var errorDescription: String? {
        "Keychain error: \(SecCopyErrorMessageString(status, nil) ?? "Unknown" as CFString)"
    }

    private var status: OSStatus {
        switch self {
        case .unhandled(let s): return s
        }
    }
}
