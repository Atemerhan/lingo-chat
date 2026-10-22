// Owner: zhasi — 设置页下载离线语言包时要准备的语言对。
import Foundation

enum OfflineLanguagePacks {
    /// 把收到的消息翻成 `preferred` 时，需要准备的源语言（不含目标语言自己）。
    /// 顺序与 `AppLanguage.allCases` 一致。哈萨克语会留在列表里，由系统报告不支持。
    static func sourceCodes(preferred: String) -> [String] {
        let target = LanguageCode.normalize(preferred)
        return AppLanguage.allCases.map(\.code).filter { $0 != target }
    }
}
