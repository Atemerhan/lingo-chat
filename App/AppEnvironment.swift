import Foundation
import SwiftUI

enum LingoPreference {
    static let preferredLanguage = "preferredLanguage"
    static let hasChosenPreferredLanguage = "hasChosenPreferredLanguage"
    static let allowsCloudTranslation = "allowsCloudTranslation"
}

/// 依赖容器。各模块负责人把占位实现换成真实实现即可，界面层不用改。
@MainActor
final class AppEnvironment: ObservableObject {
    let auth: AuthService
    let backend: BackendClient
    let crypto: MessageCrypto
    let moderation: ModerationService

    /// 翻译模块。关闭云端翻译时会用新的 `TranslationRoutingPolicy` 重建。
    /// TODO(zhasi): `TranslationRouter.policy` 是 let，运行中改不了。这里只能重建整个
    /// `TranslationModule`（含端侧会话桥和缓存容器）。如果 router 能直接改
    /// `allowCloudFallback`，界面就不用重建。另外 `TranslationCoordinator` 会先返回
    /// 缓存里的云端译文，聊天页在开关关闭时会丢掉 `engine == .cloud` 的结果并显示原文。
    @Published private(set) var translation: TranslationModule.Components

    @Published var currentUser: UserProfile?
    @Published private(set) var preferredLanguage: String
    /// 用户在首启语言页明确选过语言之后才进入登录和聊天。
    @Published private(set) var hasChosenPreferredLanguage: Bool
    /// 对应 `TranslationRoutingPolicy.allowCloudFallback`。默认开启。
    @Published private(set) var allowsCloudTranslation: Bool

    private let defaults: UserDefaults
    /// 预览里关掉，避免用真的翻译模块换掉假的 translator。
    private let rebuildTranslationOnCloudChange: Bool

    init(
        auth: AuthService,
        backend: BackendClient,
        crypto: MessageCrypto,
        moderation: ModerationService,
        translation: TranslationModule.Components,
        defaults: UserDefaults = .standard,
        rebuildTranslationOnCloudChange: Bool = true
    ) {
        self.auth = auth
        self.backend = backend
        self.crypto = crypto
        self.moderation = moderation
        self.translation = translation
        self.defaults = defaults
        self.rebuildTranslationOnCloudChange = rebuildTranslationOnCloudChange
        self.preferredLanguage = defaults.string(forKey: LingoPreference.preferredLanguage)
            ?? Self.defaultLanguage()
        self.hasChosenPreferredLanguage = defaults.bool(forKey: LingoPreference.hasChosenPreferredLanguage)
        self.allowsCloudTranslation = Self.storedAllowsCloudTranslation(defaults)
    }

    static func live() -> AppEnvironment {
        let auth: AuthService = UnimplementedAuthService()       // TODO(koki)
        let allowsCloud = storedAllowsCloudTranslation(.standard)
        return AppEnvironment(
            auth: auth,
            backend: UnimplementedBackendClient(),               // TODO(koki)
            crypto: UnimplementedMessageCrypto(),                // TODO(koki)
            moderation: UnimplementedModerationService(),        // TODO(ahi)
            translation: makeTranslation(allowsCloud: allowsCloud, auth: auth)
        )
    }

    static func makeTranslation(allowsCloud: Bool, auth: AuthService) -> TranslationModule.Components {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = allowsCloud
        return TranslationModule.make(
            supabase: SupabaseConfig.fromBundle(),
            accessToken: { try await auth.accessToken() },
            policy: policy
        )
    }

    @available(iOS 18.0, *)
    var translationBridge: TranslationSessionBridge? {
        translation.sessionBridge as? TranslationSessionBridge
    }

    func setPreferredLanguage(_ code: String) async {
        let normalized = LanguageCode.normalize(code)
        let changed = normalized != preferredLanguage
        if !hasChosenPreferredLanguage {
            hasChosenPreferredLanguage = true
            defaults.set(true, forKey: LingoPreference.hasChosenPreferredLanguage)
        }
        guard changed else { return }
        preferredLanguage = normalized
        defaults.set(normalized, forKey: LingoPreference.preferredLanguage)
        currentUser?.preferredLanguage = normalized
        // 偏好语言也要同步到服务器，方便对方客户端展示（翻译本身在本机完成，不依赖它）。
        if currentUser != nil {
            try? await backend.updatePreferredLanguage(normalized)
        }
    }

    func setAllowsCloudTranslation(_ allowed: Bool) {
        guard allowed != allowsCloudTranslation else { return }
        defaults.set(allowed, forKey: LingoPreference.allowsCloudTranslation)
        if rebuildTranslationOnCloudChange {
            translation = Self.makeTranslation(allowsCloud: allowed, auth: auth)
        }
        allowsCloudTranslation = allowed
    }

    func signOut() async {
        try? await auth.signOut()
        await translation.cache.removeAll()   // 译文是明文，退出登录时清掉
        currentUser = nil
    }

    /// TODO(koki): `BackendClient.deleteAccount` 仍是占位。接上之后这里会删掉账号并退出登录。
    func deleteAccount() async throws {
        try await backend.deleteAccount()
        await signOut()
    }

    /// 首次启动：用系统语言里第一个受支持的语言。
    nonisolated static func defaultLanguage(preferred: [String] = Locale.preferredLanguages) -> String {
        for identifier in preferred {
            if let language = AppLanguage(code: identifier) { return language.code }
        }
        return AppLanguage.english.code
    }

    private static func storedAllowsCloudTranslation(_ defaults: UserDefaults) -> Bool {
        if defaults.object(forKey: LingoPreference.allowsCloudTranslation) == nil {
            return true
        }
        return defaults.bool(forKey: LingoPreference.allowsCloudTranslation)
    }
}

func userFacingMessage(for error: Error) -> String {
    if let backend = error as? BackendError, backend == .notImplemented {
        return String(localized: "common.unavailable")
    }
    return error.localizedDescription
}
