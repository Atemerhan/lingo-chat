import XCTest
@testable import LingoChat

@MainActor
final class ChatModerationHookTests: XCTestCase {
    func testOutgoingObjectionableTextIsNotSent() async {
        let backend = RecordingBackend()
        let model = makeModel(backend: backend, filter: KeywordObjectionableContentFilter())
        model.draft = "look at this porn"
        await model.send()
        XCTAssertEqual(backend.sendCount, 0)
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertEqual(model.draft, "look at this porn")
        XCTAssertNotNil(model.errorMessage)
    }

    func testCleanOutgoingTextIsSent() async throws {
        let backend = RecordingBackend()
        let model = makeModel(backend: backend, filter: KeywordObjectionableContentFilter(terms: []))
        model.draft = "  hello  "
        await model.send()
        XCTAssertEqual(backend.sendCount, 1)
        XCTAssertEqual(model.messages.map(\.original), ["hello"])
        XCTAssertEqual(model.draft, "")
        XCTAssertNil(model.errorMessage)
    }

    func testBlockedPeerCannotBeSentAMessage() async {
        let backend = RecordingBackend()
        let moderation = StubModeration(blocked: ["peer"])
        let model = makeModel(
            backend: backend,
            filter: KeywordObjectionableContentFilter(terms: []),
            moderation: moderation
        )
        model.draft = "hello"
        await model.send()
        XCTAssertEqual(backend.sendCount, 0)
        XCTAssertTrue(model.messages.isEmpty)
    }

    func testIncomingMatchIsFlaggedAndStillShown() async {
        let model = makeModel(filter: KeywordObjectionableContentFilter())
        await model.receive(encrypted("id-1", sender: "peer", text: "this is pornography"))
        XCTAssertEqual(model.messages.count, 1)
        XCTAssertTrue(model.messages[0].isObjectionable)
        XCTAssertEqual(model.messages[0].original, "this is pornography")
    }

    func testIncomingBlockDropsTheMessage() async {
        var policy = ContentFilterPolicy()
        policy.incoming = .block
        let filter = KeywordObjectionableContentFilter(
            terms: [ObjectionableTerm("forbidden", .other)],
            policy: policy
        )
        let model = makeModel(filter: filter)
        await model.receive(encrypted("id-1", sender: "peer", text: "forbidden"))
        XCTAssertTrue(model.messages.isEmpty)
    }

    func testIncomingMessageFromBlockedUserIsDropped() async {
        let moderation = StubModeration(blocked: ["peer"])
        let model = makeModel(
            filter: KeywordObjectionableContentFilter(terms: []),
            moderation: moderation
        )
        await model.receive(encrypted("id-1", sender: "peer", text: "hello"))
        XCTAssertTrue(model.messages.isEmpty)
    }

    private func makeModel(
        backend: RecordingBackend = RecordingBackend(),
        filter: any ObjectionableContentFiltering,
        moderation: (any ModerationService)? = nil
    ) -> ChatViewModel {
        let peerKey = PublicKeyBundle(userId: "peer", publicKey: Data([1]))
        let me = UserProfile(id: "me", displayName: "Me", preferredLanguage: "en", publicKey: nil)
        let peer = UserProfile(id: "peer", displayName: "Peer", preferredLanguage: "kk", publicKey: peerKey)
        return ChatViewModel(
            conversation: Conversation(id: "c1", peer: peer, lastMessageAt: nil),
            me: me,
            targetLanguage: "en",
            backend: backend,
            crypto: EchoCrypto(),
            translator: PassthroughTranslator(),
            moderation: moderation,
            contentFilter: filter
        )
    }

    private func encrypted(_ id: String, sender: String, text: String) -> EncryptedMessage {
        EncryptedMessage(
            id: id,
            conversationId: "c1",
            senderId: sender,
            payload: EncryptedPayload(version: 1, ciphertext: Data(text.utf8), nonce: nil),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }
}

private final class RecordingBackend: BackendClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _sendCount = 0
    var sendCount: Int { lock.withLock { _sendCount } }

    func updatePreferredLanguage(_ code: String) async throws {}
    func uploadPublicKey(_ key: PublicKeyBundle) async throws {}
    func conversations() async throws -> [Conversation] { [] }
    func startConversation(withUserId userId: String) async throws -> Conversation {
        throw BackendError.notImplemented
    }
    func messages(in conversationId: String, before: Date?, limit: Int) async throws -> [EncryptedMessage] { [] }

    func send(_ payload: EncryptedPayload, to conversationId: String) async throws -> EncryptedMessage {
        lock.withLock { _sendCount += 1 }
        return EncryptedMessage(
            id: "sent",
            conversationId: conversationId,
            senderId: "me",
            payload: payload,
            createdAt: Date(timeIntervalSince1970: 1_700_000_001)
        )
    }

    func messageStream(conversationId: String) -> AsyncThrowingStream<EncryptedMessage, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

private struct EchoCrypto: MessageCrypto {
    func localPublicKey() async throws -> PublicKeyBundle {
        PublicKeyBundle(userId: "me", publicKey: Data([1]))
    }

    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload {
        EncryptedPayload(version: 1, ciphertext: Data(envelope.text.utf8), nonce: Data([9]))
    }

    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope {
        MessageEnvelope(text: String(decoding: payload.ciphertext, as: UTF8.self), sourceLanguageHint: nil)
    }
}

private struct PassthroughTranslator: MessageTranslator {
    func translate(
        messageId: String,
        text: String,
        sourceLanguage: String?,
        targetLanguage: String
    ) async throws -> TranslationResult {
        TranslationResult(
            translatedText: text,
            detectedSourceLanguage: sourceLanguage,
            engine: .passthrough,
            fromCache: false
        )
    }
}

private final class StubModeration: ModerationService, @unchecked Sendable {
    var blocked: Set<String>
    init(blocked: Set<String>) { self.blocked = blocked }
    func report(_ request: ReportRequest) async throws {}
    func block(userId: String) async throws { blocked.insert(userId) }
    func unblock(userId: String) async throws { blocked.remove(userId) }
    func blockedUserIds() async throws -> Set<String> { blocked }
}
