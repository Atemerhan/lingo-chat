// Owner: kohi（界面状态）；接收 → 解密 → 翻译这条链路由 koki（解密）和 zhasi（翻译）共同维护。
import Foundation

@MainActor
final class ChatViewModel: ObservableObject {
    struct DisplayMessage: Identifiable, Equatable {
        let id: String
        let senderId: String
        let isMine: Bool
        /// 解密后的原文（长按可查看）。
        let original: String
        let sourceLanguageHint: String?
        var translation: TranslationResult?
        var isTranslating = false
        var translationFailed = false
        /// Set when the local objectionable-content filter flags an incoming message.
        var isObjectionable = false
        let createdAt: Date

        /// 气泡默认展示的文字：别人发的消息显示译文，自己的消息显示原文。
        var displayText: String {
            guard !isMine, let translation else { return original }
            return translation.translatedText
        }

        var isTranslated: Bool {
            guard !isMine, let translation else { return false }
            return translation.engine != .passthrough
        }
    }

    @Published private(set) var messages: [DisplayMessage] = []
    @Published var draft = ""
    @Published var errorMessage: String?

    let conversation: Conversation
    private let me: UserProfile
    private let backend: BackendClient
    private let crypto: MessageCrypto
    private let translator: MessageTranslator
    private let moderation: (any ModerationService)?
    private let contentFilter: any ObjectionableContentFiltering
    private(set) var targetLanguage: String

    init(
        conversation: Conversation,
        me: UserProfile,
        targetLanguage: String,
        backend: BackendClient,
        crypto: MessageCrypto,
        translator: MessageTranslator,
        moderation: (any ModerationService)? = nil,
        contentFilter: (any ObjectionableContentFiltering)? = nil
    ) {
        self.conversation = conversation
        self.me = me
        self.targetLanguage = LanguageCode.normalize(targetLanguage)
        self.backend = backend
        self.crypto = crypto
        self.translator = translator
        self.moderation = moderation
        self.contentFilter = contentFilter ?? KeywordObjectionableContentFilter()
    }

    /// 加载历史并订阅新消息。在 `.task` 里调用，视图消失时自动取消。
    func start() async {
        do {
            // TODO(kohi): 分页加载更早的消息。
            let history = try await backend.messages(in: conversation.id, before: nil, limit: 50)
            for message in history.sorted(by: { $0.createdAt < $1.createdAt }) {
                await receive(message)
            }
            for try await message in backend.messageStream(conversationId: conversation.id) {
                await receive(message)
            }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func receive(_ message: EncryptedMessage) async {
        guard !messages.contains(where: { $0.id == message.id }) else { return }
        guard let peerKey = conversation.peer.publicKey else {
            errorMessage = String(localized: "chat.error.noPeerKey")
            return
        }

        let envelope: MessageEnvelope
        do {
            envelope = try await crypto.decrypt(message.payload, peer: peerKey)
        } catch {
            messages.append(DisplayMessage(
                id: message.id,
                senderId: message.senderId,
                isMine: message.senderId == me.id,
                original: String(localized: "chat.error.decryptFailed"),
                sourceLanguageHint: nil,
                createdAt: message.createdAt
            ))
            return
        }

        var objectionable = false
        if message.senderId != me.id {
            if await isUserBlocked(message.senderId) { return }
            // Moderation hook (ahi): flag incoming objectionable text. Keep this call if receive moves.
            let verdict = contentFilter.evaluate(envelope.text, direction: .incoming)
            if verdict.action == .block { return }
            objectionable = verdict.action == .flag
        }

        let display = DisplayMessage(
            id: message.id,
            senderId: message.senderId,
            isMine: message.senderId == me.id,
            original: envelope.text,
            sourceLanguageHint: envelope.sourceLanguageHint,
            isObjectionable: objectionable,
            createdAt: message.createdAt
        )
        messages.append(display)
        if !display.isMine {
            await translate(messageId: display.id)
        }
    }

    /// 在接收方设备上把消息翻成自己的偏好语言。失败时保留原文并标记，可点重试。
    func translate(messageId: String) async {
        guard let index = messages.firstIndex(where: { $0.id == messageId }) else { return }
        let message = messages[index]
        messages[index].isTranslating = true
        messages[index].translationFailed = false
        do {
            let result = try await translator.translate(
                messageId: message.id,
                text: message.original,
                sourceLanguage: message.sourceLanguageHint,
                targetLanguage: targetLanguage
            )
            update(messageId) { $0.translation = result; $0.isTranslating = false }
        } catch {
            update(messageId) { $0.translationFailed = true; $0.isTranslating = false }
        }
    }

    /// 偏好语言变化后重新翻译（缓存按目标语言区分，切回来时直接命中缓存）。
    func setTargetLanguage(_ code: String) async {
        let normalized = LanguageCode.normalize(code)
        guard normalized != targetLanguage else { return }
        targetLanguage = normalized
        for message in messages where !message.isMine {
            update(message.id) { $0.translation = nil }
            await translate(messageId: message.id)
        }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if await isUserBlocked(conversation.peer.id) {
            errorMessage = String(localized: "moderation.blocked.cannotSend")
            return
        }
        // Moderation hook (ahi): block outgoing objectionable text before it is encrypted. Keep this call if send moves.
        let verdict = contentFilter.evaluate(text, direction: .outgoing)
        if verdict.action == .block {
            errorMessage = String(localized: "moderation.filter.blocked")
            return
        }
        guard let peerKey = conversation.peer.publicKey else {
            errorMessage = String(localized: "chat.error.noPeerKey")
            return
        }
        do {
            // 发送方不翻译：只发原文密文，翻译交给接收方设备。
            let envelope = MessageEnvelope(text: text, sourceLanguageHint: nil)
            let payload = try await crypto.encrypt(envelope, peer: peerKey)
            let sent = try await backend.send(payload, to: conversation.id)
            draft = ""
            messages.append(DisplayMessage(
                id: sent.id,
                senderId: me.id,
                isMine: true,
                original: text,
                sourceLanguageHint: nil,
                createdAt: sent.createdAt
            ))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Block-list lookup fails open so a missing reports/blocks client does not freeze chat.
    /// The local content filter still runs.
    private func isUserBlocked(_ userId: String) async -> Bool {
        guard let moderation else { return false }
        guard let ids = try? await moderation.blockedUserIds() else { return false }
        return ids.contains(userId)
    }

    private func update(_ id: String, _ change: (inout DisplayMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }
}
