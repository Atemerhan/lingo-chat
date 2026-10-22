// Owner: zhasi
import Foundation

/// 单个翻译引擎的输出。
struct EngineOutput: Equatable, Sendable {
    let text: String
    /// 引擎识别出的源语言（若有）。
    let detectedSourceLanguage: String?
}

/// 翻译引擎抽象。`OnDeviceTranslator` 和 `CloudTranslator` 都实现它，
/// `TranslationCoordinator` 通过 `TranslationRouter` 决定调用哪一个。
protocol TranslationService: Sendable {
    var engine: TranslationEngine { get }
    /// - Parameter source: 归一化后的源语言；nil 表示未知，由引擎自行识别。
    func translate(_ text: String, from source: String?, to target: String) async throws -> EngineOutput
}
