import Foundation
import SwiftUI

/// 依赖容器。各模块负责人把占位实现换成真实实现即可，界面层不用改。
@MainActor
final class AppEnvironment: ObservableObject {
    let auth: AuthService
    let backend: BackendClient
    let crypto: MessageCrypto
    let moderation: ModerationService
    let translation: TranslationModule.Components

    @Published var currentUser: UserProfile?
    @Published private(set) var preferredLanguage: String

    private static let preferredLanguageKey = "preferredLanguage"

    init(
        auth: AuthService,
        backend: BackendClient,
        crypto: MessageCrypto,
        moderation: ModerationService,
        translation: TranslationModule.Components
    ) {
        self.auth = auth
        self.backend = backend
        self.crypto = crypto
        self.moderation = moderation
        self.translation = translation
        self.preferredLanguage = UserDefaults.standard.string(forKey: Self.preferredLanguageKey)
            ?? Self.defaultLanguage()
    }

    static func live() -> AppEnvironment {
        let supabase = SupabaseConfig.fromBundle()
        let caches = LocalCacheHandle()
        let stack = LiveSupabaseStack.make(config: supabase) {
            await caches.clear()
        }
        let translation = TranslationModule.make(
            supabase: supabase,
            accessToken: { try await stack.auth.accessToken() }
        )
        let cache = translation.cache
        caches.clear = { await cache.removeAll() }
        return AppEnvironment(
            auth: stack.auth,
            backend: stack.backend,
            crypto: stack.crypto,
            moderation: UnimplementedModerationService(),        // TODO(ahi)
            translation: translation
        )
    }

    @available(iOS 18.0, *)
    var translationBridge: TranslationSessionBridge? {
        translation.sessionBridge as? TranslationSessionBridge
    }

    func setPreferredLanguage(_ code: String) async {
        let normalized = LanguageCode.normalize(code)
        guard normalized != preferredLanguage else { return }
        preferredLanguage = normalized
        UserDefaults.standard.set(normalized, forKey: Self.preferredLanguageKey)
        currentUser?.preferredLanguage = normalized
        // 偏好语言也要同步到服务器，方便对方客户端展示（翻译本身在本机完成，不依赖它）。
        try? await backend.updatePreferredLanguage(normalized)
    }

    /// 登录后采用服务器上的偏好语言，不再写回，避免把另一台设备的选择覆盖掉。
    func applyRemotePreferredLanguage(_ code: String) {
        let normalized = LanguageCode.normalize(code)
        guard AppLanguage(code: normalized) != nil else { return }
        preferredLanguage = normalized
        UserDefaults.standard.set(normalized, forKey: Self.preferredLanguageKey)
    }

    func signOut() async {
        try? await auth.signOut()
        await translation.cache.removeAll()   // 译文是明文，退出登录时清掉
        currentUser = nil
    }

    /// 首次启动：用系统语言里第一个受支持的语言。
    nonisolated static func defaultLanguage(preferred: [String] = Locale.preferredLanguages) -> String {
        for identifier in preferred {
            if let language = AppLanguage(code: identifier) { return language.code }
        }
        return AppLanguage.english.code
    }
}
