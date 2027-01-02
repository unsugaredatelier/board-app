import Foundation
import Security

/// The key that makes this server the person's own. Only ever in the keychain; iCloud Keychain
/// carries it to their other devices.
enum AnywhereKey {
    enum Kind: String {
        /// The one every device uses.
        case shared = "owner-key"
        /// Made here and not accepted by the server yet.
        case candidate = "owner-key-new"
    }

    struct Failure: Error { let status: OSStatus }

    private static func item(_ kind: Kind) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "board.anywhere",
         kSecAttrAccount as String: kind.rawValue,
         kSecAttrSynchronizable as String: kind == .shared,
         kSecUseDataProtectionKeychain as String: true]
    }

    /// `nil` only when there is none. A locked keychain is an error, not a missing key.
    static func read(_ kind: Kind) throws -> String? {
        var query = item(kind)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ key: String, _ kind: Kind) throws {
        // Readable while the phone is locked: uploads also run in the background.
        let value: [String: Any] = [kSecValueData as String: Data(key.utf8),
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(item(kind) as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item(kind).merging(value) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func remove(_ kind: Kind) throws {
        let status = SecItemDelete(item(kind) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}
