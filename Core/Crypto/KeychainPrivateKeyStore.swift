// Owner: koki — X25519 私钥只放在本机 Keychain，按登录用户 id 分条目。
import CryptoKit
import Foundation
import Security

protocol PrivateKeyStore: Sendable {
    func loadOrCreate(account: String) throws -> Curve25519.KeyAgreement.PrivateKey
    func delete(account: String) throws
}

/// 本机钥匙串。换一台设备或删掉 App 后旧密文解不开，多设备同步是 TODO(koki)。
struct KeychainPrivateKeyStore: PrivateKeyStore, Sendable {
    var service: String

    init(service: String = "com.hotahbas.lingochat.e2ee") {
        self.service = service
    }

    func loadOrCreate(account: String) throws -> Curve25519.KeyAgreement.PrivateKey {
        if let data = try copyData(account: account) {
            if let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) {
                return key
            }
            try delete(account: account)
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        try add(key.rawRepresentation, account: account)
        return key
    }

    func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw MessageCryptoError.keyUnavailable
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func copyData(account: String) throws -> Data? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { throw MessageCryptoError.keyUnavailable }
            return data
        case errSecItemNotFound:
            return nil
        default:
            throw MessageCryptoError.keyUnavailable
        }
    }

    private func add(_ data: Data, account: String) throws {
        var query = baseQuery(account: account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw MessageCryptoError.keyUnavailable }
    }
}

/// 单元测试用的内存钥匙串。每个 account 一把私钥。
final class InMemoryPrivateKeyStore: PrivateKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: Data] = [:]

    func loadOrCreate(account: String) throws -> Curve25519.KeyAgreement.PrivateKey {
        try lock.withLock {
            if let data = keys[account] {
                return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
            }
            let key = Curve25519.KeyAgreement.PrivateKey()
            keys[account] = key.rawRepresentation
            return key
        }
    }

    func delete(account: String) throws {
        lock.withLock { keys[account] = nil }
    }
}
