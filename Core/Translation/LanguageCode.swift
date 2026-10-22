// Owner: zhasi — 翻译模块
import Foundation

/// MVP 首批支持的语言。`rawValue` 就是存进 `profiles.preferred_language` 的 BCP-47 代码。
enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case chineseSimplified = "zh-Hans"
    case english = "en"
    case russian = "ru"
    case kazakh = "kk"
    case arabic = "ar"
    case spanish = "es"

    var id: String { rawValue }
    var code: String { rawValue }

    /// 语言自称，用于语言选择器（不随界面语言变化）。
    var nativeName: String {
        switch self {
        case .chineseSimplified: return "简体中文"
        case .english: return "English"
        case .russian: return "Русский"
        case .kazakh: return "Қазақша"
        case .arabic: return "العربية"
        case .spanish: return "Español"
        }
    }

    var isRightToLeft: Bool { LanguageCode.isRightToLeft(code) }

    init?(code: String) {
        self.init(rawValue: LanguageCode.normalize(code))
    }
}

/// 语言代码工具。全模块统一用 `normalize` 之后的代码做比较、路由和缓存键。
enum LanguageCode {
    /// 把各种写法归一化：`zh`、`zh-CN`、`zh_Hans_CN` → `zh-Hans`；`zh-TW`/`zh-Hant` → `zh-Hant`；
    /// `en-US`、`en-Latn-US` → `en`；其他语言只保留小写的主语言子标签。
    static func normalize(_ code: String) -> String {
        let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
        let parts = cleaned.split(separator: "-").map { $0.lowercased() }
        guard let primary = parts.first, !primary.isEmpty else { return cleaned.lowercased() }

        if primary == "zh" {
            let rest = Set(parts.dropFirst())
            if rest.contains("hant") || !rest.isDisjoint(with: ["tw", "hk", "mo"]) {
                return "zh-Hant"
            }
            return "zh-Hans"
        }
        return primary
    }

    static func isRightToLeft(_ code: String) -> Bool {
        Locale.Language(identifier: normalize(code)).characterDirection == .rightToLeft
    }

    static func localeLanguage(_ code: String) -> Locale.Language {
        Locale.Language(identifier: normalize(code))
    }
}
