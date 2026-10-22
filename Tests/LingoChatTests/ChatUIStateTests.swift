import XCTest
@testable import LingoChat

@MainActor
final class ChatUIStateTests: XCTestCase {
    func testIncomingCloudTranslationShownWhenAllowed() async {
        let translator = PreviewTranslator()
        let model = makeModel(allowsCloud: true, translator: translator)
        await model.receive(incoming("Сәлем", source: "kk"))

        let message = model.messages[0]
        XCTAssertEqual(message.displayText, "Hello! How are you?")
        XCTAssertTrue(message.isTranslated)
        XCTAssertFalse(message.cloudTranslationSuppressed)
        XCTAssertFalse(message.translationFailed)
        XCTAssertEqual(translator.requests.map(\.targetLanguage), ["en"])
    }

    func testCachedCloudResultHiddenWhenCloudDisabled() async {
        let translator = PreviewTranslator()
        translator.fixedResult = TranslationResult(
            translatedText: "Hello",
            detectedSourceLanguage: "kk",
            engine: .cloud,
            fromCache: true
        )
        let model = makeModel(allowsCloud: false, translator: translator)
        await model.receive(incoming("Сәлем", source: "kk"))

        let message = model.messages[0]
        XCTAssertEqual(message.displayText, "Сәлем")
        XCTAssertTrue(message.cloudTranslationSuppressed)
        XCTAssertFalse(message.isTranslated)
        XCTAssertFalse(message.translationFailed)
    }

    func testUnsupportedPairShowsCloudOffStatus() async {
        let translator = PreviewTranslator()
        translator.error = TranslationError.unsupportedLanguagePair(source: "kk", target: "en")
        let model = makeModel(allowsCloud: false, translator: translator)
        await model.receive(incoming("Сәлем", source: "kk"))

        let message = model.messages[0]
        XCTAssertEqual(message.displayText, "Сәлем")
        XCTAssertTrue(message.cloudTranslationSuppressed)
        XCTAssertFalse(message.translationFailed)
    }

    func testOnDeviceTranslationStillShownWhenCloudDisabled() async {
        let translator = PreviewTranslator()
        translator.fixedResult = TranslationResult(
            translatedText: "Hola",
            detectedSourceLanguage: "en",
            engine: .onDevice,
            fromCache: false
        )
        let model = makeModel(allowsCloud: false, translator: translator)
        await model.receive(incoming("Hello", source: "en"))

        let message = model.messages[0]
        XCTAssertEqual(message.displayText, "Hola")
        XCTAssertTrue(message.isTranslated)
        XCTAssertFalse(message.cloudTranslationSuppressed)
    }

    func testTranslationFailureKeepsOriginal() async {
        let translator = PreviewTranslator()
        translator.error = DummyError()
        let model = makeModel(allowsCloud: true, translator: translator)
        await model.receive(incoming("Hello", source: "en"))

        let message = model.messages[0]
        XCTAssertEqual(message.displayText, "Hello")
        XCTAssertTrue(message.translationFailed)
        XCTAssertFalse(message.cloudTranslationSuppressed)
    }

    func testOwnMessagesAreNotTranslated() async {
        let translator = PreviewTranslator()
        let model = makeModel(allowsCloud: true, translator: translator)
        await model.receive(incoming("Hi Aidos", source: "en", sender: "me"))

        XCTAssertEqual(model.messages[0].displayText, "Hi Aidos")
        XCTAssertTrue(model.messages[0].isMine)
        XCTAssertTrue(translator.requests.isEmpty)
    }

    func testChangingLanguageRetranslatesVisibleIncomingHistory() async {
        let translator = PreviewTranslator()
        let model = makeModel(allowsCloud: true, translator: translator)
        await model.receive(incoming("Сәлем", source: "kk", id: "in"))
        await model.receive(incoming("Hi", source: "en", id: "out", sender: "me"))

        await model.setTargetLanguage("es")

        XCTAssertEqual(model.targetLanguage, "es")
        XCTAssertEqual(translator.requests.map(\.messageId), ["in", "in"])
        XCTAssertEqual(translator.requests.last?.targetLanguage, "es")
    }

    func testTurningCloudOffRetranslatesAndHidesCloudText() async {
        let translator = PreviewTranslator()
        let model = makeModel(allowsCloud: true, translator: translator)
        await model.receive(incoming("Сәлем", source: "kk"))
        XCTAssertEqual(model.messages[0].displayText, "Hello! How are you?")

        translator.fixedResult = TranslationResult(
            translatedText: "Hello! How are you?",
            detectedSourceLanguage: "kk",
            engine: .cloud,
            fromCache: true
        )
        await model.applyCloudTranslationSetting(false, translator: translator)

        XCTAssertFalse(model.allowsCloudTranslation)
        XCTAssertEqual(model.messages[0].displayText, "Сәлем")
        XCTAssertTrue(model.messages[0].cloudTranslationSuppressed)
    }

    func testSendTrimsDraftAndKeepsOwnText() async {
        let model = makeModel()
        model.draft = "  hello  "
        await model.send()

        XCTAssertEqual(model.draft, "")
        XCTAssertEqual(model.messages.last?.original, "hello")
        XCTAssertEqual(model.messages.last?.isMine, true)
    }

    func testEmptyDraftDoesNotSend() async {
        let model = makeModel()
        model.draft = "   "
        await model.send()
        XCTAssertTrue(model.messages.isEmpty)
    }

    func testMissingPeerKeyDoesNotAppendMessage() async {
        let peer = UserProfile(id: "peer", displayName: "Aidos", preferredLanguage: "kk", publicKey: nil)
        let model = makeModel(peer: peer)
        await model.receive(incoming("Сәлем", source: "kk"))
        XCTAssertTrue(model.messages.isEmpty)
        XCTAssertNotNil(model.errorMessage)
    }

    func testChoosingTheCurrentLanguageCompletesOnboarding() async {
        let defaults = UserDefaults(suiteName: "lingochat.test.\(UUID().uuidString)")!
        let environment = AppEnvironment(
            auth: PreviewAuth(),
            backend: PreviewBackend.sample(),
            crypto: PreviewCrypto(),
            moderation: PreviewModeration(),
            translation: TranslationModule.Components(
                translator: PreviewTranslator(),
                cache: InMemoryTranslationCache(),
                router: TranslationRouter(availability: nil),
                sessionBridge: nil
            ),
            defaults: defaults,
            rebuildTranslationOnCloudChange: false
        )
        XCTAssertFalse(environment.hasChosenPreferredLanguage)
        await environment.setPreferredLanguage(environment.preferredLanguage)
        XCTAssertTrue(environment.hasChosenPreferredLanguage)
    }

    func testMakeTranslationHonorsCloudPolicy() async {
        let components = AppEnvironment.makeTranslation(allowsCloud: false, auth: PreviewAuth())
        do {
            _ = try await components.translator.translate(
                messageId: "kk-1",
                text: "Сәлем",
                sourceLanguage: "kk",
                targetLanguage: "en"
            )
            XCTFail("Kazakh needs cloud translation")
        } catch let error as TranslationError {
            guard case .unsupportedLanguagePair = error else {
                XCTFail("unexpected \(error)")
                return
            }
        } catch {
            XCTFail("unexpected \(error)")
        }
    }

    func testCloudTranslationPreferencePersistsAndDefaultsOn() {
        let suite = "lingochat.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let environment = makeEnvironment(defaults: defaults)
        XCTAssertTrue(environment.allowsCloudTranslation)

        environment.setAllowsCloudTranslation(false)
        let reloaded = makeEnvironment(defaults: defaults)
        XCTAssertFalse(reloaded.allowsCloudTranslation)
    }

    private func makeEnvironment(defaults: UserDefaults) -> AppEnvironment {
        AppEnvironment(
            auth: PreviewAuth(),
            backend: PreviewBackend.sample(),
            crypto: PreviewCrypto(),
            moderation: PreviewModeration(),
            translation: TranslationModule.Components(
                translator: PreviewTranslator(),
                cache: InMemoryTranslationCache(),
                router: TranslationRouter(availability: nil),
                sessionBridge: nil
            ),
            defaults: defaults,
            rebuildTranslationOnCloudChange: false
        )
    }

    private func makeModel(
        allowsCloud: Bool = true,
        translator: PreviewTranslator = PreviewTranslator(),
        peer: UserProfile? = nil
    ) -> ChatViewModel {
        let peerKey = PublicKeyBundle(userId: "peer", publicKey: Data([1]))
        let resolvedPeer = peer ?? UserProfile(
            id: "peer",
            displayName: "Aidos",
            preferredLanguage: "kk",
            publicKey: peerKey
        )
        let me = UserProfile(id: "me", displayName: "Me", preferredLanguage: "en", publicKey: nil)
        return ChatViewModel(
            conversation: Conversation(id: "c1", peer: resolvedPeer, lastMessageAt: nil),
            me: me,
            targetLanguage: "en",
            allowsCloudTranslation: allowsCloud,
            backend: PreviewBackend.sample(),
            crypto: PreviewCrypto(),
            translator: translator
        )
    }

    private func incoming(
        _ text: String,
        source: String,
        id: String = "m1",
        sender: String = "peer"
    ) -> EncryptedMessage {
        EncryptedMessage(
            id: id,
            conversationId: "c1",
            senderId: sender,
            payload: PreviewCrypto.payload(text: text, source: source),
            createdAt: Date()
        )
    }
}
