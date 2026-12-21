import Foundation
import Security

/// Stores BYOK AI Caption API keys strictly in macOS Keychain
/// (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), never in plaintext UserDefaults or logs.
public final class KeychainKeyStore: @unchecked Sendable {
    public static let shared = KeychainKeyStore()
    private let service = "com.crispvanelabs.orbpane.byok-captions"

    public init() {}

    public func saveKey(_ apiKey: String, for slotID: UUID) {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteKey(for: slotID)
            return
        }
        let account = slotID.uuidString
        let data = Data(trimmed.utf8)

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    public func readKey(for slotID: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: slotID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteKey(for slotID: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: slotID.uuidString
        ]
        SecItemDelete(query as CFDictionary)
    }

    public func maskedPreview(for slotID: UUID) -> String {
        guard let key = readKey(for: slotID), !key.isEmpty else { return "" }
        if key.count <= 4 {
            return String(repeating: "•", count: key.count)
        }
        return "••••••••" + key.suffix(4)
    }
}
