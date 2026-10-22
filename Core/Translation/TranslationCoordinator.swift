// Owner: zhasi — `MessageTranslator` 的默认实现：缓存 → 语言识别 → 路由 → 引擎 → 写缓存。
import Foundation

final class TranslationCoordinator: MessageTranslator {
    private let cache: TranslationCache
    private let router: TranslationRouter
    private let detector: LanguageDetecting
    private let onDevice: TranslationService?
    private let cloud: TranslationService?
    private let inFlight = InFlightTranslations()

    init(
        cache: TranslationCache,
        router: TranslationRouter,
        detector: LanguageDetecting = NLLanguageDetector(),
        onDevice: TranslationService?,
        cloud: TranslationService?
    ) {
        self.cache = cache
        self.router = router
        self.detector = detector
        self.onDevice = onDevice
        self.cloud = cloud
    }

    func translate(
        messageId: String,
        text: String,
        sourceLanguage: String?,
        targetLanguage: String
    ) async throws -> TranslationResult {
        let target = LanguageCode.normalize(targetLanguage)

        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return TranslationResult(translatedText: text, detectedSourceLanguage: nil, engine: .passthrough, fromCache: false)
        }

        if let cached = await cache.entry(messageId: messageId, targetLanguage: target) {
            return TranslationResult(
                translatedText: cached.translatedText,
                detectedSourceLanguage: cached.sourceLanguage,
                engine: cached.engine,
                fromCache: true
            )
        }

        // 同一条消息同一目标语言的并发请求（例如列表快速滚动）只翻一次，避免重复花云端的钱。
        let key = TranslationCacheKey.make(messageId: messageId, targetLanguage: target)
        return try await inFlight.run(key: key) { [self] in
            try await self.performTranslation(
                messageId: messageId,
                text: text,
                sourceLanguage: sourceLanguage,
                target: target
            )
        }
    }

    private func performTranslation(
        messageId: String,
        text: String,
        sourceLanguage: String?,
        target: String
    ) async throws -> TranslationResult {
        let source = sourceLanguage.map(LanguageCode.normalize) ?? detector.detectLanguage(of: text)
        let route = await router.route(source: source, target: target)

        let output: EngineOutput
        let engine: TranslationEngine

        switch route {
        case .passthrough:
            return TranslationResult(translatedText: text, detectedSourceLanguage: source, engine: .passthrough, fromCache: false)

        case .unavailable:
            throw TranslationError.unsupportedLanguagePair(source: source, target: target)

        case .onDevice:
            do {
                guard let onDevice else { throw TranslationError.onDeviceUnavailable }
                output = try await onDevice.translate(text, from: source, to: target)
                engine = .onDevice
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard router.policy.allowCloudFallback, let cloud else { throw error }
                if let source { await router.markOnDeviceFailed(source: source, target: target) }
                output = try await cloud.translate(text, from: source, to: target)
                engine = .cloud
            }

        case .cloud:
            guard let cloud else { throw TranslationError.cloudNotConfigured }
            output = try await cloud.translate(text, from: source, to: target)
            engine = .cloud
        }

        let detected = output.detectedSourceLanguage ?? source

        await cache.store(CachedTranslationEntry(
            messageId: messageId,
            targetLanguage: target,
            translatedText: output.text,
            sourceLanguage: detected,
            engine: engine
        ))
        return TranslationResult(translatedText: output.text, detectedSourceLanguage: detected, engine: engine, fromCache: false)
    }
}

/// 按键合并进行中的翻译任务。
actor InFlightTranslations {
    private var tasks: [String: Task<TranslationResult, Error>] = [:]

    func run(
        key: String,
        operation: @escaping @Sendable () async throws -> TranslationResult
    ) async throws -> TranslationResult {
        if let existing = tasks[key] {
            return try await existing.value
        }
        let task = Task { try await operation() }
        tasks[key] = task
        defer { tasks[key] = nil }
        return try await task.value
    }
}
