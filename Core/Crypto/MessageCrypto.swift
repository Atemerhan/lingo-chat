// Owner: koki — 端到端加密（CryptoKit）
//
// 与翻译模块的约定（zhasi）：
// - 服务器只存 `EncryptedPayload`；解密后的 `MessageEnvelope.text` 交给 `MessageTranslator`。
// - `MessageEnvelope.sourceLanguageHint` 可选：发送方知道自己输入的语言时可以带上，
//   放在加密信封里，服务器看不到；没有时接收端自动识别。
import CryptoKit
import Foundation

/// 加密前 / 解密后的明文信封。
struct MessageEnvelope: Codable, Equatable, Sendable {
    var text: String
    var sourceLanguageHint: String?
}

/// 用户的公钥（存在 `profiles.public_key`，base64 的 32 字节 rawRepresentation）。
struct PublicKeyBundle: Codable, Equatable, Sendable {
    let userId: String
    /// X25519（Curve25519 KeyAgreement）公钥的 rawRepresentation，32 字节。
    let publicKey: Data
}

/// 服务器上 `messages` 表存的内容（只有密文）。
struct EncryptedPayload: Codable, Equatable, Sendable {
    /// 格式版本。`1`：JSON `MessageEnvelope` 经 ChaChaPoly 密封。
    /// `nonce` 是 12 字节 nonce；`ciphertext` 是密文拼接 16 字节 tag。
    var version: Int
    var ciphertext: Data
    /// 12 字节 ChaChaPoly nonce。为空时 `ciphertext` 视为 combined box（nonce ‖ 密文 ‖ tag）。
    var nonce: Data?
}

protocol MessageCrypto: Sendable {
    /// 本机的公钥；首次调用时生成密钥对并存入 Keychain（按当前登录用户分条目）。
    func localPublicKey() async throws -> PublicKeyBundle
    /// - Parameter peer: 一对一会话里对方的公钥。
    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload
    /// - Parameter peer: 一对一会话里对方的公钥。X25519 密钥协商双方算出的共享密钥相同，
    ///   所以自己发出的消息也能用同一个 peer 公钥解开（多设备同步时再细化，TODO(koki)）。
    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope
}

enum MessageCryptoError: Error, Equatable {
    case notImplemented
    case keyUnavailable
    case decryptionFailed
    case invalidPublicKey
    case invalidPayload
}

extension MessageCryptoError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .notImplemented: return "Encryption is not available yet."
        case .keyUnavailable: return "The encryption key is not available."
        case .decryptionFailed: return "The message could not be decrypted."
        case .invalidPublicKey: return "The encryption key is not valid."
        case .invalidPayload: return "The encrypted message is not valid."
        }
    }
}

/// 占位实现。没有 Supabase 配置时后端仍用它；加密本身用 `CryptoKitMessageCrypto`。
struct UnimplementedMessageCrypto: MessageCrypto {
    func localPublicKey() async throws -> PublicKeyBundle { throw MessageCryptoError.notImplemented }
    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload {
        throw MessageCryptoError.notImplemented
    }
    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope {
        throw MessageCryptoError.notImplemented
    }
}

/// CryptoKit 实现。私钥经 `PrivateKeyStore` 存放，默认是本机 Keychain。
struct CryptoKitMessageCrypto: MessageCrypto {
    private let keys: any PrivateKeyStore
    private let userId: @Sendable () async -> String

    init(
        keys: any PrivateKeyStore = KeychainPrivateKeyStore(),
        userId: @escaping @Sendable () async -> String = { "" }
    ) {
        self.keys = keys
        self.userId = userId
    }

    func localPublicKey() async throws -> PublicKeyBundle {
        let id = await userId()
        guard !id.isEmpty else { throw MessageCryptoError.keyUnavailable }
        return try await publicKey(for: id)
    }

    /// 登录流程在 session 刚写好、`currentUser` 闭包还不可靠时直接按 user id 取公钥。
    func publicKey(for userId: String) async throws -> PublicKeyBundle {
        let account = userId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !account.isEmpty else { throw MessageCryptoError.keyUnavailable }
        let privateKey = try keys.loadOrCreate(account: account)
        return PublicKeyBundle(userId: account, publicKey: privateKey.publicKey.rawRepresentation)
    }

    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload {
        let privateKey = try await currentPrivateKey()
        return try MessageCipher.encrypt(envelope, myPrivate: privateKey, peerPublicKey: peer.publicKey)
    }

    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope {
        let privateKey = try await currentPrivateKey()
        return try MessageCipher.decrypt(payload, myPrivate: privateKey, peerPublicKey: peer.publicKey)
    }

    func deletePrivateKey(for userId: String) throws {
        let account = userId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !account.isEmpty else { return }
        try keys.delete(account: account)
    }

    private func currentPrivateKey() async throws -> Curve25519.KeyAgreement.PrivateKey {
        let id = await userId()
        guard !id.isEmpty else { throw MessageCryptoError.keyUnavailable }
        return try keys.loadOrCreate(account: id.lowercased())
    }
}
