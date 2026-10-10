import Foundation
import Security
public protocol CredentialStore: Sendable {
    func read(_ key: String) throws -> String
    func write(_ value: String, key: String) throws
    func remove(_ key: String) throws
}
public struct KeychainStore: CredentialStore {
    public init() {}
    private func query(_ key: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.Mail.credentials", kSecAttrAccount as String: key] }
    public func read(_ key: String) throws -> String {
        var q = query(key); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        guard status != errSecItemNotFound else { throw MailError.missingCredential }
        guard status == errSecSuccess, let data = result as? Data, let value = String(data: data, encoding: .utf8) else { throw KeychainError(status: status) }
        return value
    }
    public func write(_ value: String, key: String) throws {
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(query(key) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var q = query(key); q.merge(attributes) { _, new in new }; q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let add = SecItemAdd(q as CFDictionary, nil); guard add == errSecSuccess else { throw KeychainError(status: add) }
        } else if status != errSecSuccess { throw KeychainError(status: status) }
    }
    public func remove(_ key: String) throws {
        let status = SecItemDelete(query(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
public struct KeychainError: LocalizedError, Sendable {
    public let status: OSStatus
    public var errorDescription: String? { (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)" }
}
