#if DEBUG
import Foundation

struct PreviewAuth: AuthService {
    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        preferredLanguage: String?
    ) async throws -> UserProfile {
        throw BackendError.notImplemented
    }
    func signOut() async throws {}
    func currentUser() async -> UserProfile? { nil }
    func accessToken() async throws -> String? { nil }
}

struct PreviewCrypto: MessageCrypto {
    func localPublicKey() async throws -> PublicKeyBundle {
        PublicKeyBundle(userId: "me", publicKey: Data("me-key".utf8))
    }

    func encrypt(_ envelope: MessageEnvelope, peer: PublicKeyBundle) async throws -> EncryptedPayload {
        Self.payload(text: envelope.text, source: envelope.sourceLanguageHint)
    }

    func decrypt(_ payload: EncryptedPayload, peer: PublicKeyBundle) async throws -> MessageEnvelope {
        guard let envelope = try? JSONDecoder().decode(MessageEnvelope.self, from: payload.ciphertext) else {
            throw MessageCryptoError.decryptionFailed
        }
        return envelope
    }

    static func payload(text: String, source: String?) -> EncryptedPayload {
        let envelope = MessageEnvelope(text: text, sourceLanguageHint: source)
        let data = (try? JSONEncoder().encode(envelope)) ?? Data()
        return EncryptedPayload(version: 0, ciphertext: data, nonce: nil)
    }
}

final class PreviewTranslator: MessageTranslator, @unchecked Sendable {
    struct Request: Equatable {
        let messageId: String
        let text: String
        let sourceLanguage: String?
        let targetLanguage: String
    }

    var allowsCloud: Bool
    var error: Error?
    var fixedResult: TranslationResult?
    private let lock = NSLock()
    private var recorded: [Request] = []

    init(allowsCloud: Bool = true) {
        self.allowsCloud = allowsCloud
    }

    var requests: [Request] { lock.withLock { recorded } }

    func translate(
        messageId: String,
        text: String,
        sourceLanguage: String?,
        targetLanguage: String
    ) async throws -> TranslationResult {
        let request = Request(
            messageId: messageId,
            text: text,
            sourceLanguage: sourceLanguage,
            targetLanguage: targetLanguage
        )
        lock.withLock { recorded.append(request) }
        if let error { throw error }
        if let fixedResult { return fixedResult }

        let source = sourceLanguage.map(LanguageCode.normalize)
        let target = LanguageCode.normalize(targetLanguage)
        if let source, source == target {
            return TranslationResult(
                translatedText: text,
                detectedSourceLanguage: source,
                engine: .passthrough,
                fromCache: false
            )
        }
        if source == "kk" || source == nil {
            if !allowsCloud {
                throw TranslationError.unsupportedLanguagePair(source: source, target: target)
            }
            return TranslationResult(
                translatedText: "Hello! How are you?",
                detectedSourceLanguage: source ?? "kk",
                engine: .cloud,
                fromCache: false
            )
        }
        if source == "ar" {
            return TranslationResult(
                translatedText: "[\(target)] \(text)",
                detectedSourceLanguage: "ar",
                engine: .onDevice,
                fromCache: false
            )
        }
        return TranslationResult(
            translatedText: "[\(target)] \(text)",
            detectedSourceLanguage: source,
            engine: .onDevice,
            fromCache: false
        )
    }
}

final class PreviewBackend: BackendClient, @unchecked Sendable {
    let me: UserProfile
    let peer: UserProfile
    let arabicPeer: UserProfile
    private let lock = NSLock()
    private var stored: [EncryptedMessage]

    init(me: UserProfile, peer: UserProfile, arabicPeer: UserProfile, messages: [EncryptedMessage]) {
        self.me = me
        self.peer = peer
        self.arabicPeer = arabicPeer
        self.stored = messages
    }

    var primaryConversation: Conversation {
        Conversation(id: "c1", peer: peer, lastMessageAt: Date().addingTimeInterval(-60))
    }

    static func sample() -> PreviewBackend {
        let me = UserProfile(
            id: "me",
            displayName: "Kohi",
            preferredLanguage: "en",
            publicKey: PublicKeyBundle(userId: "me", publicKey: Data("me-key".utf8))
        )
        let peer = UserProfile(
            id: "peer-aidos",
            displayName: "Aidos",
            preferredLanguage: "kk",
            publicKey: PublicKeyBundle(userId: "peer-aidos", publicKey: Data("aidos-key".utf8))
        )
        let arabicPeer = UserProfile(
            id: "peer-layla",
            displayName: "Layla",
            preferredLanguage: "ar",
            publicKey: PublicKeyBundle(userId: "peer-layla", publicKey: Data("layla-key".utf8))
        )
        let now = Date()
        let messages = [
            EncryptedMessage(
                id: "m1",
                conversationId: "c1",
                senderId: peer.id,
                payload: PreviewCrypto.payload(text: "Сәлем! Қалайсың?", source: "kk"),
                createdAt: now.addingTimeInterval(-120)
            ),
            EncryptedMessage(
                id: "m2",
                conversationId: "c1",
                senderId: me.id,
                payload: PreviewCrypto.payload(text: "Hi Aidos", source: "en"),
                createdAt: now.addingTimeInterval(-60)
            ),
            EncryptedMessage(
                id: "m3",
                conversationId: "c2",
                senderId: arabicPeer.id,
                payload: PreviewCrypto.payload(text: "مرحبًا، كيف حالك؟", source: "ar"),
                createdAt: now.addingTimeInterval(-600)
            )
        ]
        return PreviewBackend(me: me, peer: peer, arabicPeer: arabicPeer, messages: messages)
    }

    func updatePreferredLanguage(_ code: String) async throws {}
    func uploadPublicKey(_ key: PublicKeyBundle) async throws {}

    func conversations() async throws -> [Conversation] {
        let latestAidos = lock.withLock { stored.filter { $0.conversationId == "c1" }.map(\.createdAt).max() }
        let latestLayla = lock.withLock { stored.filter { $0.conversationId == "c2" }.map(\.createdAt).max() }
        return [
            Conversation(id: "c1", peer: peer, lastMessageAt: latestAidos),
            Conversation(id: "c2", peer: arabicPeer, lastMessageAt: latestLayla)
        ]
    }

    func startConversation(withUserId userId: String) async throws -> Conversation {
        throw BackendError.notImplemented
    }

    func messages(in conversationId: String, before: Date?, limit: Int) async throws -> [EncryptedMessage] {
        lock.withLock {
            stored
                .filter { message in
                    message.conversationId == conversationId && (before == nil || message.createdAt < (before ?? .distantFuture))
                }
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(limit)
                .map { $0 }
        }
    }

    func send(_ payload: EncryptedPayload, to conversationId: String) async throws -> EncryptedMessage {
        let message = EncryptedMessage(
            id: UUID().uuidString,
            conversationId: conversationId,
            senderId: me.id,
            payload: payload,
            createdAt: Date()
        )
        lock.withLock { stored.append(message) }
        return message
    }

    func messageStream(conversationId: String) -> AsyncThrowingStream<EncryptedMessage, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func deleteAccount() async throws {}
    func insertBlock(blockedUserId: String) async throws -> BlockRecord { throw BackendError.notImplemented }
    func deleteBlock(blockedUserId: String) async throws {}
    func listBlocks() async throws -> [BlockRecord] { [] }
    func insertReport(_ draft: BackendReportDraft) async throws -> ReportRecord { throw BackendError.notImplemented }
    func deleteReport(id: String) async throws {}
    func listReports() async throws -> [ReportRecord] { [] }
}

final class PreviewModeration: ModerationService, @unchecked Sendable {
    private let lock = NSLock()
    private var blocked: Set<String> = []
    private(set) var reports: [ReportRequest] = []

    func report(_ request: ReportRequest) async throws {
        lock.withLock { reports.append(request) }
    }

    func block(userId: String) async throws {
        lock.withLock { blocked.insert(userId) }
    }

    func unblock(userId: String) async throws {
        lock.withLock { blocked.remove(userId) }
    }

    func blockedUserIds() async throws -> Set<String> {
        lock.withLock { blocked }
    }
}

extension AppEnvironment {
    static func preview(
        hasChosenLanguage: Bool = true,
        signedIn: Bool = true,
        allowsCloud: Bool = true,
        hasAcceptedLegal: Bool = true,
        language: String = AppLanguage.english.code
    ) -> AppEnvironment {
        let suite = "lingochat.preview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let normalized = LanguageCode.normalize(language)
        if hasChosenLanguage {
            defaults.set(true, forKey: LingoPreference.hasChosenPreferredLanguage)
            defaults.set(normalized, forKey: LingoPreference.preferredLanguage)
        }
        defaults.set(allowsCloud, forKey: LingoPreference.allowsCloudTranslation)

        let backend = PreviewBackend.sample()
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = allowsCloud
        let components = TranslationModule.Components(
            translator: PreviewTranslator(allowsCloud: allowsCloud),
            cache: InMemoryTranslationCache(),
            router: TranslationRouter(availability: AppleLanguageAvailabilityChecker(), policy: policy),
            sessionBridge: TranslationSessionBridge()
        )
        let environment = AppEnvironment(
            auth: PreviewAuth(),
            backend: backend,
            crypto: PreviewCrypto(),
            moderation: PreviewModeration(),
            translation: components,
            defaults: defaults,
            rebuildTranslationOnCloudChange: false
        )
        if hasAcceptedLegal {
            environment.legalConsent.accept()
        }
        if signedIn {
            var profile = backend.me
            profile.preferredLanguage = normalized
            environment.currentUser = profile
        }
        return environment
    }
}

extension ChatViewModel.DisplayMessage {
    enum PreviewState {
        case translating
        case translated
        case failed
        case cloudOff
    }

    static func previewIncoming(
        original: String = "Сәлем! Қалайсың?",
        source: String = "kk",
        translation: String? = "Hello! How are you?",
        engine: TranslationEngine = .cloud,
        state: PreviewState = .translated
    ) -> ChatViewModel.DisplayMessage {
        let result = translation.map {
            TranslationResult(
                translatedText: $0,
                detectedSourceLanguage: source,
                engine: engine,
                fromCache: false
            )
        }
        switch state {
        case .translating:
            return ChatViewModel.DisplayMessage(
                id: "preview-translating",
                senderId: "peer",
                isMine: false,
                original: original,
                sourceLanguageHint: source,
                isTranslating: true,
                createdAt: Date()
            )
        case .failed:
            return ChatViewModel.DisplayMessage(
                id: "preview-failed",
                senderId: "peer",
                isMine: false,
                original: original,
                sourceLanguageHint: source,
                translationFailed: true,
                createdAt: Date()
            )
        case .cloudOff:
            return ChatViewModel.DisplayMessage(
                id: "preview-cloud-off",
                senderId: "peer",
                isMine: false,
                original: original,
                sourceLanguageHint: source,
                translation: result,
                cloudTranslationSuppressed: true,
                createdAt: Date()
            )
        case .translated:
            return ChatViewModel.DisplayMessage(
                id: "preview-translated-\(original.hashValue)",
                senderId: "peer",
                isMine: false,
                original: original,
                sourceLanguageHint: source,
                translation: result,
                createdAt: Date()
            )
        }
    }

    static func previewMine(text: String = "Hi Aidos") -> ChatViewModel.DisplayMessage {
        ChatViewModel.DisplayMessage(
            id: "preview-mine",
            senderId: "me",
            isMine: true,
            original: text,
            sourceLanguageHint: "en",
            createdAt: Date()
        )
    }
}
#endif
