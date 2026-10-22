// Owner: koki — X25519 + HKDF-SHA256 + ChaChaPoly.
//
// 会话密钥只由「自己的私钥 + 对方的公钥」推导。MessageCrypto 的 encrypt/decrypt
// 没有 conversation id 参数，所以 HKDF 的 info 用固定的协议字符串，而不是草稿里的
// conversation id。X25519 共享秘密本身已经绑定这一对密钥；一对用户也只有一个会话。
// 多设备再细化：TODO(koki)。
import CryptoKit
import Foundation

enum MessageCipher {
    static let formatVersion = 1
    /// HKDF salt。和密钥草稿里的 `lingochat-v1` 一致。
    static let salt = Data("lingochat-v1".utf8)
    /// HKDF info。双方必须用同一段字节，所以不能依赖调用方没传进来的会话 id。
    static let sharedInfo = Data("lingochat-e2ee-v1".utf8)

    static func sessionKey(
        myPrivate: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Data
    ) throws -> SymmetricKey {
        guard peerPublicKey.count == 32 else { throw MessageCryptoError.invalidPublicKey }
        let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublicKey)
        let shared = try myPrivate.sharedSecretFromKeyAgreement(with: peer)
        return shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: sharedInfo,
            outputByteCount: 32
        )
    }

    static func encrypt(
        _ envelope: MessageEnvelope,
        myPrivate: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Data
    ) throws -> EncryptedPayload {
        let key = try sessionKey(myPrivate: myPrivate, peerPublicKey: peerPublicKey)
        let plaintext = try JSONEncoder().encode(envelope)
        let sealed = try ChaChaPoly.seal(plaintext, using: key)
        let combined = sealed.combined
        guard combined.count > 12 else { throw MessageCryptoError.invalidPayload }
        return EncryptedPayload(
            version: formatVersion,
            ciphertext: Data(combined.dropFirst(12)),
            nonce: Data(combined.prefix(12))
        )
    }

    static func decrypt(
        _ payload: EncryptedPayload,
        myPrivate: Curve25519.KeyAgreement.PrivateKey,
        peerPublicKey: Data
    ) throws -> MessageEnvelope {
        guard payload.version == formatVersion else { throw MessageCryptoError.invalidPayload }
        let key = try sessionKey(myPrivate: myPrivate, peerPublicKey: peerPublicKey)
        let combined = try combinedBox(payload)
        let box: ChaChaPoly.SealedBox
        do {
            box = try ChaChaPoly.SealedBox(combined: combined)
        } catch {
            throw MessageCryptoError.invalidPayload
        }
        let plain: Data
        do {
            plain = try ChaChaPoly.open(box, using: key)
        } catch {
            throw MessageCryptoError.decryptionFailed
        }
        do {
            return try JSONDecoder().decode(MessageEnvelope.self, from: plain)
        } catch {
            throw MessageCryptoError.decryptionFailed
        }
    }

    /// `nonce` + (`ciphertext` ‖ tag)。没有 nonce 时，把 ciphertext 当成 combined box。
    private static func combinedBox(_ payload: EncryptedPayload) throws -> Data {
        if let nonce = payload.nonce {
            guard nonce.count == 12, payload.ciphertext.count >= 16 else {
                throw MessageCryptoError.invalidPayload
            }
            return nonce + payload.ciphertext
        }
        guard payload.ciphertext.count > 12 + 16 else { throw MessageCryptoError.invalidPayload }
        return payload.ciphertext
    }
}
