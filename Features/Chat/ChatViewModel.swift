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
        var translation: TranslationResult? = nil
        var isTranslating = false
        var translationFailed = false
        /// 这条消息需要云端翻译，但用户关掉了云端翻译，所以显示原文。
        var cloudTranslationSuppressed = false
        let createdAt: Date

        /// 气泡默认展示的文字：别人发的消息显示译文，自己的消息显示原文。
        var displayText: String {
            if cloudTranslationSuppressed { return original }
            guard !isMine, let translation else { return original }
            return translation.translatedText
        }

        var isTranslated: Bool {
            guard !isMine, !cloudTranslationSuppressed, let translation else { return false }
            switch translation.engine {
            case .onDevice, .cloud: return true
            case .passthrough, .unavailable: return false
            }
        }

        /// 云端翻译关闭且端侧不支持时，气泡展示原文并可以显示提示。
        var showsTranslationUnavailableHint: Bool {
            translation?.showsUnavailableHint == true && !isMine
        }
    }

    @Published private(set) var messages: [DisplayMessage] = []
    @Published var draft = ""
    @Published var errorMessage: String?
    @Published private(set) var isSending = false

    let conversation: Conversation
    private let me: UserProfile
    private let backend: BackendClient
    private let crypto: MessageCrypto
    private var translator: MessageTranslator
    private(set) var targetLanguage: String
    private(set) var allowsCloudTranslation: Bool
    private var translationGeneration: [String: Int] = [:]

    init(
        conversation: Conversation,
        me: UserProfile,
        targetLanguage: String,
        allowsCloudTranslation: Bool,
        backend: BackendClient,
        crypto: MessageCrypto,
        translator: MessageTranslator
    ) {
        self.conversation = conversation
        self.me = me
        self.targetLanguage = LanguageCode.normalize(targetLanguage)
        self.allowsCloudTranslation = allowsCloudTranslation
        self.backend = backend
        self.crypto = crypto
        self.translator = translator
    }

    /// 进入页面时对齐当前偏好，避免 NavigationLink 提前创建时拿到旧值。
    func adopt(targetLanguage: String, allowsCloudTranslation: Bool, translator: MessageTranslator) {
        self.targetLanguage = LanguageCode.normalize(targetLanguage)
        self.allowsCloudTranslation = allowsCloudTranslation
        self.translator = translator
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
            errorMessage = userFacingMessage(for: error)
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

        let display = DisplayMessage(
            id: message.id,
            senderId: message.senderId,
            isMine: message.senderId == me.id,
            original: envelope.text,
            sourceLanguageHint: envelope.sourceLanguageHint,
            createdAt: message.createdAt
        )
        messages.append(display)
        if !display.isMine {
            await translate(messageId: display.id)
        }
    }

    /// 在接收方设备上把消息翻成自己的偏好语言。失败时保留原文并标记，可点重试。
    /// 云端翻译关闭时，需要云端的消息保留原文，不把明文送去云端（由重建后的 router 保证）。
    func translate(messageId: String) async {
        guard messages.contains(where: { $0.id == messageId }) else { return }
        translationGeneration[messageId, default: 0] += 1
        let generation = translationGeneration[messageId] ?? 0
        update(messageId) {
            $0.isTranslating = true
            $0.translationFailed = false
            if $0.cloudTranslationSuppressed {
                $0.translation = nil
            }
            $0.cloudTranslationSuppressed = false
        }
        guard let message = messages.first(where: { $0.id == messageId }) else { return }

        do {
            let result = try await translator.translate(
                messageId: message.id,
                text: message.original,
                sourceLanguage: message.sourceLanguageHint,
                targetLanguage: targetLanguage
            )
            guard !Task.isCancelled, translationGeneration[messageId] == generation else { return }
            update(messageId) {
                $0.translation = result
                $0.isTranslating = false
                $0.translationFailed = false
                // 缓存可能在路由之前返回旧的云端译文，或 router 返回 .unavailable。开关关闭时不展示云端译文。
                $0.cloudTranslationSuppressed = (result.engine == .unavailable) || (result.engine == .cloud && !allowsCloudTranslation)
            }
        } catch is CancellationError {
            guard translationGeneration[messageId] == generation else { return }
            update(messageId) { $0.isTranslating = false }
        } catch {
            guard !Task.isCancelled, translationGeneration[messageId] == generation else { return }
            let needsCloud = (error as? TranslationError).map { failure in
                if case .unsupportedLanguagePair = failure { return true }
                return false
            } ?? false
            update(messageId) {
                $0.isTranslating = false
                if needsCloud && !allowsCloudTranslation {
                    $0.translation = nil
                    $0.translationFailed = false
                    $0.cloudTranslationSuppressed = true
                } else {
                    $0.translationFailed = true
                    $0.cloudTranslationSuppressed = false
                }
            }
        }
    }

    /// 偏好语言变化后重新翻译（缓存按目标语言区分，切回来时直接命中缓存）。
    func setTargetLanguage(_ code: String) async {
        let normalized = LanguageCode.normalize(code)
        guard normalized != targetLanguage else { return }
        targetLanguage = normalized
        await retranslateIncoming()
    }

    func applyCloudTranslationSetting(_ allowed: Bool, translator: MessageTranslator) async {
        self.translator = translator
        guard allowed != allowsCloudTranslation else { return }
        allowsCloudTranslation = allowed
        await retranslateIncoming()
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        guard let peerKey = conversation.peer.publicKey else {
            errorMessage = String(localized: "chat.error.noPeerKey")
            return
        }
        isSending = true
        defer { isSending = false }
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
            errorMessage = userFacingMessage(for: error)
        }
    }

    private func retranslateIncoming() async {
        let ids = messages.filter { !$0.isMine }.map(\.id)
        for id in ids {
            update(id) {
                $0.translation = nil
                $0.translationFailed = false
                $0.cloudTranslationSuppressed = false
            }
            await translate(messageId: id)
        }
    }

    private func update(_ id: String, _ change: (inout DisplayMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }
}
