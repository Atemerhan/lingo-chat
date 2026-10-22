import Foundation
@testable import LingoChat

/// 可配置的端侧可用性，记录查询次数。
final class MockAvailability: OnDeviceAvailabilityChecking, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [String: OnDeviceAvailability]
    private var defaultStatus: OnDeviceAvailability
    private(set) var queries: [String] = []

    init(_ statuses: [String: OnDeviceAvailability] = [:], default defaultStatus: OnDeviceAvailability = .installed) {
        self.statuses = statuses
        self.defaultStatus = defaultStatus
    }

    var queryCount: Int { lock.withLock { queries.count } }

    func status(from source: String, to target: String) async -> OnDeviceAvailability {
        lock.withLock {
            let key = "\(source)>\(target)"
            queries.append(key)
            return statuses[key] ?? defaultStatus
        }
    }
}

/// 假的翻译引擎：返回 "[engine:target] text"，可设置为抛错，记录调用次数。
final class MockEngine: TranslationService, @unchecked Sendable {
    let engine: TranslationEngine
    private let lock = NSLock()
    private var _calls = 0
    var error: Error?
    var detected: String?
    var delayNanoseconds: UInt64 = 0

    init(_ engine: TranslationEngine, error: Error? = nil, detected: String? = nil) {
        self.engine = engine
        self.error = error
        self.detected = detected
    }

    var calls: Int { lock.withLock { _calls } }

    func translate(_ text: String, from source: String?, to target: String) async throws -> EngineOutput {
        lock.withLock { _calls += 1 }
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        if let error { throw error }
        return EngineOutput(text: "[\(engine.rawValue):\(target)] \(text)", detectedSourceLanguage: detected ?? source)
    }
}

struct FixedDetector: LanguageDetecting {
    let language: String?
    func detectLanguage(of text: String) -> String? { language }
}

struct DummyError: Error {}
