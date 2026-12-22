import Foundation
import Security

/// Stores BYOK AI Caption API keys strictly in macOS Keychain, never in plaintext UserDefaults or logs.
///
/// Uses the data protection keychain, the only one on macOS that honors
/// `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`; the default file-based keychain ignores it. The data
/// protection keychain needs a build signed with a team identity and a `keychain-access-groups` or
/// application-identifier entitlement. Builds without one (ad-hoc, local) fall back to the login keychain.
public final class KeychainKeyStore: @unchecked Sendable {
    public static let shared = KeychainKeyStore()
    private let service = "com.crispvanelabs.orbpane.byok-captions"

    public init() {}

    private func baseQuery(for slotID: UUID, dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: slotID.uuidString
        ]
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private func write(_ data: Data, for slotID: UUID, dataProtection: Bool) -> OSStatus {
        let query = baseQuery(for: slotID, dataProtection: dataProtection)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        return SecItemAdd(query.merging(attributes) { _, new in new } as CFDictionary, nil)
    }

    private func read(for slotID: UUID, dataProtection: Bool) -> (status: OSStatus, data: Data?) {
        var query = baseQuery(for: slotID, dataProtection: dataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return (status, result as? Data)
    }

    /// Returns false when the key could not be stored, so the UI never reports a key that was lost.
    @discardableResult
    public func saveKey(_ apiKey: String, for slotID: UUID) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteKey(for: slotID)
            return true
        }
        let data = Data(trimmed.utf8)
        let status = write(data, for: slotID, dataProtection: true)
        if status == errSecSuccess {
            SecItemDelete(baseQuery(for: slotID, dataProtection: false) as CFDictionary)
            return true
        }
        guard status == errSecMissingEntitlement else { return false }
        return write(data, for: slotID, dataProtection: false) == errSecSuccess
    }

    public func readKey(for slotID: UUID) -> String? {
        let protected = read(for: slotID, dataProtection: true)
        if protected.status == errSecSuccess, let data = protected.data {
            return String(data: data, encoding: .utf8)
        }
        let legacy = read(for: slotID, dataProtection: false)
        guard legacy.status == errSecSuccess, let data = legacy.data,
              let key = String(data: data, encoding: .utf8) else {
            return nil
        }
        if protected.status == errSecItemNotFound {
            saveKey(key, for: slotID) // Move a key saved by an earlier version
        }
        return key
    }

    public func deleteKey(for slotID: UUID) {
        SecItemDelete(baseQuery(for: slotID, dataProtection: true) as CFDictionary)
        SecItemDelete(baseQuery(for: slotID, dataProtection: false) as CFDictionary)
    }

    public func maskedPreview(for slotID: UUID) -> String {
        guard let key = readKey(for: slotID), !key.isEmpty else { return "" }
        if key.count <= 4 {
            return String(repeating: "•", count: key.count)
        }
        return "••••••••" + key.suffix(4)
    }
}
