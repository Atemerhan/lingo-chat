// Owner: zhasi
import Foundation

/// 翻译相关的用户设置。
///
/// 「允许云端翻译」的 UserDefaults 键是 `allowCloudTranslation`（默认开）。
/// 这是稳定标识：隐私政策（ahi，`docs/privacy-policy.md`）会引用这个键，不要改名。
/// 关闭后 `TranslationRouter` 不会返回 `.cloud`，`TranslationCoordinator` 也不会调用 `CloudTranslator`。
enum TranslationSettings {
    /// Stable UserDefaults key. Do not rename.
    static let allowCloudTranslationKey = "allowCloudTranslation"

    static func allowCloudTranslation(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: allowCloudTranslationKey) != nil else { return true }
        return defaults.bool(forKey: allowCloudTranslationKey)
    }

    static func setAllowCloudTranslation(_ allowed: Bool, defaults: UserDefaults = .standard) {
        defaults.set(allowed, forKey: allowCloudTranslationKey)
    }
}
