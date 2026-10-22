// Owner: zhasi — Apple Translation 框架（端侧、离线、免费）
//
// API 版本说明：
// - iOS 17.4：只有系统翻译弹窗（translationPresentation），没有可编程 API → 本 App 在 17.x 上全部走云端。
// - iOS 18：`LanguageAvailability` + `TranslationSession`，但会话只能通过 SwiftUI 的
//   `.translationTask` 修饰符拿到 → 用 `TranslationSessionBridge` + `TranslationHostView` 桥接。
// - iOS 26：新增 `TranslationSession(installedSource:target:)`，语言包已安装时可以不依赖视图直接翻译。
import Foundation
import SwiftUI
import Translation

// MARK: - 可用性查询

@available(iOS 18.0, *)
struct AppleLanguageAvailabilityChecker: OnDeviceAvailabilityChecking {
    func status(from source: String, to target: String) async -> OnDeviceAvailability {
        let availability = LanguageAvailability()
        let status = await availability.status(
            from: LanguageCode.localeLanguage(source),
            to: LanguageCode.localeLanguage(target)
        )
        switch status {
        case .installed: return .installed
        case .supported: return .supported
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }
}

// MARK: - 端侧翻译引擎

@available(iOS 18.0, *)
final class OnDeviceTranslator: TranslationService, @unchecked Sendable {
    let engine: TranslationEngine = .onDevice
    private let bridge: TranslationSessionBridge

    init(bridge: TranslationSessionBridge) {
        self.bridge = bridge
    }

    func translate(_ text: String, from source: String?, to target: String) async throws -> EngineOutput {
        #if compiler(>=6.2) // Xcode 26 / iOS 26 SDK 才有直接初始化的 API
        if #available(iOS 26.0, *), let source {
            let status = await LanguageAvailability().status(
                from: LanguageCode.localeLanguage(source),
                to: LanguageCode.localeLanguage(target)
            )
            if status == .installed {
                let session = try TranslationSession(
                    installedSource: LanguageCode.localeLanguage(source),
                    target: LanguageCode.localeLanguage(target)
                )
                let response = try await session.translate(text)
                return EngineOutput(
                    text: response.targetText,
                    detectedSourceLanguage: LanguageCode.normalize(response.sourceLanguage.maximalIdentifier)
                )
            }
        }
        #endif
        return try await bridge.translate(text, source: source, target: target)
    }
}

// MARK: - iOS 18 会话桥

/// 把"只能在 SwiftUI 视图里拿到 TranslationSession"的 API 包装成普通的 async 调用。
///
/// 工作方式：请求进入队列 → 设置/失效 `configuration` → `TranslationHostView` 的
/// `.translationTask` 回调拿到会话 → `process(_:)` 处理同语言对的所有请求。
/// 处理期间不改 configuration（Apple 文档：配置变更后继续使用旧会话会崩溃）。
@available(iOS 18.0, *)
@MainActor
final class TranslationSessionBridge: ObservableObject {
    @Published private(set) var configuration: TranslationSession.Configuration?

    private struct Job {
        let text: String
        let source: Locale.Language?
        let target: Locale.Language
        let continuation: CheckedContinuation<EngineOutput, Error>
    }

    private var pending: [Job] = []
    private var isProcessing = false
    private var isHostAttached = false

    init() {}

    nonisolated func translate(_ text: String, source: String?, target: String) async throws -> EngineOutput {
        try await withCheckedThrowingContinuation { continuation in
            Task { @MainActor in
                self.enqueue(Job(
                    text: text,
                    source: source.map(LanguageCode.localeLanguage),
                    target: LanguageCode.localeLanguage(target),
                    continuation: continuation
                ))
            }
        }
    }

    func hostDidAppear() {
        isHostAttached = true
        scheduleNextIfNeeded()
    }

    func hostDidDisappear() {
        isHostAttached = false
        let jobs = pending
        pending.removeAll()
        jobs.forEach { $0.continuation.resume(throwing: TranslationError.onDeviceUnavailable) }
    }

    /// 由 `TranslationHostView` 的 `.translationTask` 回调调用。
    func process(_ session: TranslationSession) async {
        guard let configuration else { return }
        isProcessing = true
        let batch = pending.filter { matches($0, configuration) }
        pending.removeAll { matches($0, configuration) }

        for job in batch {
            do {
                let response = try await session.translate(job.text)
                job.continuation.resume(returning: EngineOutput(
                    text: response.targetText,
                    detectedSourceLanguage: LanguageCode.normalize(response.sourceLanguage.maximalIdentifier)
                ))
            } catch {
                job.continuation.resume(throwing: error)
            }
        }
        isProcessing = false
        scheduleNextIfNeeded()
    }

    private func enqueue(_ job: Job) {
        guard isHostAttached else {
            job.continuation.resume(throwing: TranslationError.onDeviceUnavailable)
            return
        }
        pending.append(job)
        scheduleNextIfNeeded()
    }

    private func scheduleNextIfNeeded() {
        guard isHostAttached, !isProcessing, let next = pending.first else { return }
        if let current = configuration, current.source == next.source, current.target == next.target {
            // 同一语言对：失效配置以触发新一轮 translationTask。
            configuration?.invalidate()
        } else {
            configuration = TranslationSession.Configuration(source: next.source, target: next.target)
        }
    }

    private func matches(_ job: Job, _ configuration: TranslationSession.Configuration) -> Bool {
        job.source == configuration.source && job.target == configuration.target
    }
}

/// 隐形宿主视图，挂在 RootView 的 background 上，整个 App 生命周期内存在。
@available(iOS 18.0, *)
struct TranslationHostView: View {
    @ObservedObject var bridge: TranslationSessionBridge

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .translationTask(bridge.configuration) { session in
                await bridge.process(session)
            }
            .onAppear { bridge.hostDidAppear() }
            .onDisappear { bridge.hostDidDisappear() }
    }
}
