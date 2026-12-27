import Foundation
import Security

/// Keeps the cloud clients' tokens and secrets in the login Keychain: one
/// generic password per key, under one service name. Values are UTF-8.
///
/// Items stay on this Mac: `kSecAttrSynchronizable` is never given, and
/// without it the Keychain neither adds nor returns synchronised items. The
/// data protection keychain is not used either, since it needs an
/// application identifier the app is not signed with.
final class KeychainSecretStore: SecretStore {
    let service: String

    init(service: String) {
        self.service = service
    }

    /// The app's own store: its bundle identifier with ".cloud".
    static func forApp() -> KeychainSecretStore {
        KeychainSecretStore(service: "\(Bundle.main.bundleIdentifier ?? "com.roundbytes.notboringscreenshot").cloud")
    }

    /// nil when there is no such item or it cannot be read.
    func get(key: String) -> String? {
        var query = item(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Replaces the item's value, or adds the item.
    func set(key: String, value: String) throws {
        let data = Data(value.utf8)
        let change = [kSecValueData as String: data] as CFDictionary
        let updated = SecItemUpdate(item(key) as CFDictionary, change)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw Self.failure(updated) }
        var added = item(key)
        added[kSecValueData as String] = data
        var status = SecItemAdd(added as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // Another writer added the item in between: replace its value instead.
            status = SecItemUpdate(item(key) as CFDictionary, change)
        }
        guard status == errSecSuccess else { throw Self.failure(status) }
    }

    /// An item that is not there counts as deleted.
    func delete(key: String) throws {
        let status = SecItemDelete(item(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.failure(status) }
    }

    /// The attributes that name the item for `key`.
    private func item(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }

    /// Carries the status number only, never a key or a value.
    private static func failure(_ status: OSStatus) -> SecretStoreError {
        .Failed(message: "keychain status \(status)")
    }
}
