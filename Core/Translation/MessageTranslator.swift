// Owner: zhasi — 翻译模块对外 API。其他模块（聊天页等）只依赖这个文件里的类型。
import Foundation

/// 实际完成翻译的引擎。
enum TranslationEngine: String, Codable, Sendable {
    /// Apple Translation 框架，设备端离线翻译。
    case onDevice
    /// Supabase Edge Function `translate` → 云端大模型。
    case cloud
    /// 源语言与目标语言相同（或文本为空），原样返回，没有调用任何引擎。
    case passthrough
    /// 端侧翻译不了，且用户关闭了云端翻译（设置键 `allowCloudTranslation`）。
    /// `translatedText` 仍是原文。稳定 raw value：`unavailable`。聊天界面用它显示提示。
    case unavailable
}

struct TranslationResult: Equatable, Sendable {
    let translatedText: String
    /// 归一化后的源语言代码；无法判断时为 nil。
    let detectedSourceLanguage: String?
    let engine: TranslationEngine
    /// 是否命中本地缓存。
    let fromCache: Bool

    /// 聊天气泡用这个判断要不要显示“无法翻译、已显示原文”。
    var showsUnavailableHint: Bool { engine == .unavailable }
}

/// 聊天页使用的翻译入口：收到消息并解密后，按接收者的偏好语言调用。
protocol MessageTranslator: Sendable {
    /// - Parameters:
    ///   - messageId: 消息 id，和 `targetLanguage` 一起作为缓存键。
    ///   - text: 解密后的原文。
    ///   - sourceLanguage: 已知的源语言（例如加密信封里的提示），未知传 nil，会自动识别。
    ///   - targetLanguage: 接收者的偏好语言（BCP-47，如 `zh-Hans`）。
    func translate(
        messageId: String,
        text: String,
        sourceLanguage: String?,
        targetLanguage: String
    ) async throws -> TranslationResult
}

enum TranslationError: Error, Equatable {
    /// 端侧和云端都不可用（例如关闭了云端兜底而端侧不支持该语言对）。
    case unsupportedLanguagePair(source: String?, target: String)
    /// 当前系统版本不支持端侧翻译，或没有挂载 TranslationHostView。
    case onDeviceUnavailable
    /// 没有配置云端翻译（缺少 SUPABASE_URL）。
    case cloudNotConfigured
    case invalidEndpoint
    case textTooLong(limit: Int)
    case unauthorized
    case rateLimited
    case http(status: Int)
    case invalidResponse
}
