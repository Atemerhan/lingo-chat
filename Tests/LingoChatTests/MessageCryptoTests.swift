import CryptoKit
import Security
import XCTest
@testable import LingoChat

/// X25519 密钥协商和 ChaChaPoly 往返。不连 Supabase，私钥放在内存里。
final class MessageCryptoTests: XCTestCase {
    func testEncryptDecryptRoundTrip() async throws {
        let alice = makeCrypto("alice")
        let bob = makeCrypto("bob")
        let aliceKey = try await alice.localPublicKey()
        let bobKey = try await bob.localPublicKey()
        let envelope = MessageEnvelope(text: "Сәлем, Қалың қалай?", sourceLanguageHint: "kk")

        let payload = try await alice.encrypt(envelope, peer: bobKey)
        XCTAssertEqual(payload.version, MessageCipher.formatVersion)
        XCTAssertEqual(payload.nonce?.count, 12)
        XCTAssertGreaterThan(payload.ciphertext.count, 16)

        let received = try await bob.decrypt(payload, peer: aliceKey)
        XCTAssertEqual(received, envelope)

        // 自己发出去的消息用对方公钥也能解开，ChatViewModel 走的就是这条路径。
        let echoed = try await alice.decrypt(payload, peer: bobKey)
        XCTAssertEqual(echoed, envelope)
    }

    func testRoundTripWithoutLanguageHint() async throws {
        let alice = makeCrypto("alice")
        let bob = makeCrypto("bob")
        let envelope = MessageEnvelope(text: "hello", sourceLanguageHint: nil)
        let payload = try await alice.encrypt(envelope, peer: try await bob.localPublicKey())
        let received = try await bob.decrypt(payload, peer: try await alice.localPublicKey())
        XCTAssertEqual(received, envelope)
        XCTAssertNil(received.sourceLanguageHint)
    }

    func testSharedKeyAgreement() throws {
        let alice = Curve25519.KeyAgreement.PrivateKey()
        let bob = Curve25519.KeyAgreement.PrivateKey()
        let carol = Curve25519.KeyAgreement.PrivateKey()

        let aliceWithBob = try MessageCipher.sessionKey(
            myPrivate: alice,
            peerPublicKey: bob.publicKey.rawRepresentation
        )
        let bobWithAlice = try MessageCipher.sessionKey(
            myPrivate: bob,
            peerPublicKey: alice.publicKey.rawRepresentation
        )
        let aliceWithCarol = try MessageCipher.sessionKey(
            myPrivate: alice,
            peerPublicKey: carol.publicKey.rawRepresentation
        )

        XCTAssertEqual(keyBytes(aliceWithBob), keyBytes(bobWithAlice))
        XCTAssertNotEqual(keyBytes(aliceWithBob), keyBytes(aliceWithCarol))
        XCTAssertEqual(keyBytes(aliceWithBob).count, 32)
    }

    func testWrongPeerCannotDecrypt() async throws {
        let alice = makeCrypto("alice")
        let bob = makeCrypto("bob")
        let carol = makeCrypto("carol")
        let payload = try await alice.encrypt(
            MessageEnvelope(text: "secret", sourceLanguageHint: "en"),
            peer: try await bob.localPublicKey()
        )
        do {
            _ = try await carol.decrypt(payload, peer: try await alice.localPublicKey())
            XCTFail("Carol must not open Alice and Bob's box")
        } catch MessageCryptoError.decryptionFailed {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testTamperedCiphertextFails() async throws {
        let alice = makeCrypto("alice")
        let bob = makeCrypto("bob")
        let payload = try await alice.encrypt(
            MessageEnvelope(text: "intact", sourceLanguageHint: nil),
            peer: try await bob.localPublicKey()
        )
        var corrupted = payload.ciphertext
        corrupted[0] ^= 0xff
        let tampered = EncryptedPayload(version: payload.version, ciphertext: corrupted, nonce: payload.nonce)
        do {
            _ = try await bob.decrypt(tampered, peer: try await alice.localPublicKey())
            XCTFail("tampered ciphertext should not decrypt")
        } catch MessageCryptoError.decryptionFailed {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testUnknownVersionIsRejected() async throws {
        let alice = makeCrypto("alice")
        let bob = makeCrypto("bob")
        let payload = try await alice.encrypt(
            MessageEnvelope(text: "v1", sourceLanguageHint: nil),
            peer: try await bob.localPublicKey()
        )
        let future = EncryptedPayload(version: 99, ciphertext: payload.ciphertext, nonce: payload.nonce)
        do {
            _ = try await bob.decrypt(future, peer: try await alice.localPublicKey())
            XCTFail("unknown version should be rejected")
        } catch MessageCryptoError.invalidPayload {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testInMemoryPrivateKeyStorePersistenceAndDeletion() throws {
        let store = InMemoryPrivateKeyStore()
        let account = UUID().uuidString.lowercased()

        let first = try store.loadOrCreate(account: account)
        let second = try store.loadOrCreate(account: account)
        XCTAssertEqual(first.publicKey.rawRepresentation, second.publicKey.rawRepresentation)

        try store.delete(account: account)
        let replacement = try store.loadOrCreate(account: account)
        XCTAssertNotEqual(first.publicKey.rawRepresentation, replacement.publicKey.rawRepresentation)
    }

    func testKeychainKeepsTheSamePrivateKey() throws {
        let probeService = "com.hotahbas.lingochat.e2ee.probe.\(UUID().uuidString)"
        let probeQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: probeService,
            kSecAttrAccount as String: "probe",
            kSecValueData as String: Data([0x01]),
        ]
        let probeStatus = SecItemAdd(probeQuery as CFDictionary, nil)
        SecItemDelete(probeQuery as CFDictionary)
        if probeStatus == errSecMissingEntitlement {
            throw XCTSkip("Keychain access requires code-signing entitlements (skipped under CODE_SIGNING_ALLOWED=NO)")
        }

        let store = KeychainPrivateKeyStore(service: "com.hotahbas.lingochat.e2ee.tests.\(UUID().uuidString)")
        let account = UUID().uuidString.lowercased()
        defer { try? store.delete(account: account) }

        let first = try store.loadOrCreate(account: account)
        let second = try store.loadOrCreate(account: account)
        XCTAssertEqual(first.publicKey.rawRepresentation, second.publicKey.rawRepresentation)

        try store.delete(account: account)
        let replacement = try store.loadOrCreate(account: account)
        XCTAssertNotEqual(first.publicKey.rawRepresentation, replacement.publicKey.rawRepresentation)
        try store.delete(account: account)
    }

    private func makeCrypto(_ userId: String) -> CryptoKitMessageCrypto {
        CryptoKitMessageCrypto(keys: InMemoryPrivateKeyStore(), userId: { userId })
    }

    private func keyBytes(_ key: SymmetricKey) -> [UInt8] {
        key.withUnsafeBytes { Array($0) }
    }
}
