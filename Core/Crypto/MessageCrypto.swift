// Owner: koki — 端到端加密（CryptoKit）
//
// 这里只有接口。koki 会单独提交 CryptoKit 实现（密钥生成/Keychain 存储/密钥协商/AEAD），
// 并决定 `EncryptedPayload` 的最终字段和 `profiles.public_key` 的格式。
//
// 与翻译模块的约定（zhasi）：
// - 服务器只存 `EncryptedPayload`；解密后的 `MessageEnvelope.text` 交给 `MessageTranslator`。
// - `MessageEnvelope.sourceLanguageHint` 可选：发送方知道自己输入的语言时可以带上，
//   放在加密信封里，服务器看不到；没有时接收端自动识别。
import Foundation

/// 加密前 / 解密后的明文信封。
struct MessageEnvelope: Codable, Equatable, Sendable {
    var text: String
    var sourceLanguageHint: String?
}

/// 用户的公钥（存在 `profiles.public_key`）。
struct PublicKeyBundle: Codable, Equatable, Sendable {
    let userId: String
    /// TODO(koki): 确定编码（例如 Curve25519 KeyAgreement rawRepresentation）。
    let publicKey: Data
}

/// 服务器上 `messages` 表存的内容（只有密文）。
struct EncryptedPayload: Codable, Equatable, Sendable {
    /// TODO(koki): 确定字段（版本号、nonce、密文、发送方密钥 id 等）。
    var version: Int
    var ciphertext: Data
    var nonce: Data?
}

protocol MessageCrypto: Sendable {
    /// 本机的公钥；首次调用时生成密钥对并存入 Keychain。
    func localPublicKey() async throws -> PublicKeyBundle
    /// - Parameter peer: 一对一会话里对方的公钥。
    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload
    /// - Parameter peer: 一对一会话里对方的公钥。若用 X25519 密钥协商，双方算出的共享密钥相同，
    ///   所以自己发出的消息也能用同一个 peer 公钥解开（多设备同步时再细化，TODO(koki)）。
    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope
}

enum MessageCryptoError: Error, Equatable {
    case notImplemented
    case keyUnavailable
    case decryptionFailed
}

/// 占位实现：所有方法都抛 `.notImplemented`，保证 App 能编译、能跑 UI。
/// TODO(koki): 用 CryptoKit 实现替换。
struct UnimplementedMessageCrypto: MessageCrypto {
    func localPublicKey() async throws -> PublicKeyBundle { throw MessageCryptoError.notImplemented }
    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload {
        throw MessageCryptoError.notImplemented
    }
    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope {
        throw MessageCryptoError.notImplemented
    }
}
