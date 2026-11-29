import Foundation
import Security

protocol CredentialStore: Sendable {
    func load() throws -> Data?
    func save(_ data: Data) throws
}
extension CredentialStore {
    func loadGrant() throws -> T3Grant? {
        guard let data = try load() else { return nil }
        return try JSONDecoder().decode(T3Grant.self, from: data)
    }
    func saveGrant(_ grant: T3Grant) throws { try save(JSONEncoder().encode(grant)) }
}
struct KeychainCredentialStore: CredentialStore {
    private let service = "com.eliophan.pillbox.t3"
    private let account = "local"
    func load() throws -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return data
    }
    func save(_ data: Data) throws {
        let status = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var query = baseQuery
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(query as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        } else if status != errSecSuccess { throw KeychainError(status: status) }
    }
    private var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
}
struct KeychainError: Error { let status: OSStatus }
