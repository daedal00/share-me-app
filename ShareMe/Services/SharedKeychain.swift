import Foundation
import Security
import ShareMeKit

/// Where the keys of shared collections are. They stay on this device: a copy from iCloud could replace newer keys with
/// older ones. The Keychain usually keeps them when the app is deleted, and then installing it again brings the collections back.
struct SharedKeychain: SharedSecrets {
    struct Failure: Error { let status: OSStatus }

    var service = "ShareMe.shared"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    func all() throws -> [String: Data] {
        var request = query
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        request[kSecReturnAttributes as String] = true
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw Failure(status: status) }
        let named = items.compactMap { item -> (String, Data)? in
            guard let name = item[kSecAttrAccount as String] as? String, let data = item[kSecValueData as String] as? Data else { return nil }
            return (name, data)
        }
        return Dictionary(named, uniquingKeysWith: { first, _ in first })
    }

    func set(_ data: Data?, for name: String) throws {
        var item = query
        item[kSecAttrAccount as String] = name
        guard let data else {
            let status = SecItemDelete(item as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
            return
        }
        // Changed in place, so the old one isn't gone before the new one is there.
        let values: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(item as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(item.merging(values) { $1 } as CFDictionary, nil) }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
