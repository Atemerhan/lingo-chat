import Combine
import Foundation
import SwiftUI

enum LingoPreference {
    static let preferredLanguage = "preferredLanguage"
    static let hasChosenPreferredLanguage = "hasChosenPreferredLanguage"
    /// Stable UserDefaults key shared with `TranslationSettings` and referenced in `docs/privacy-policy.md`.
    static let allowsCloudTranslation = TranslationSettings.allowCloudTranslationKey
}

/// 依赖容器。整合 Auth、Supabase 后端、X25519/ChaChaPoly E2EE、端侧+云端混合翻译与内容合规模块。
@MainActor
final class AppEnvironment: ObservableObject {
    let auth: AuthService
    let backend: BackendClient
    let crypto: MessageCrypto
    let moderation: ModerationService
    @Published private(set) var translation: TranslationModule.Components
    let contentFilter: any ObjectionableContentFiltering
    let legalConsent: LegalConsentStore

    @Published var currentUser: UserProfile?
    @Published private(set) var preferredLanguage: String
    /// 用户在首启语言页明确选过语言之后才进入登录和聊天。
    @Published private(set) var hasChosenPreferredLanguage: Bool
    /// 对应 `TranslationRoutingPolicy.allowCloudFallback`。默认开启。
    @Published private(set) var allowsCloudTranslation: Bool

    private let defaults: UserDefaults
    private let rebuildTranslationOnCloudChange: Bool
    private let moderationUserID: ModerationUserID
    private var cancellables: Set<AnyCancellable> = []

    init(
        auth: AuthService,
        backend: BackendClient,
        crypto: MessageCrypto,
        moderation: ModerationService,
        translation: TranslationModule.Components,
        contentFilter: any ObjectionableContentFiltering = KeywordObjectionableContentFilter(),
        legalConsent: LegalConsentStore? = nil,
        moderationUserID: ModerationUserID = ModerationUserID(),
        defaults: UserDefaults = .standard,
        rebuildTranslationOnCloudChange: Bool = true
    ) {
        self.auth = auth
        self.backend = backend
        self.crypto = crypto
        self.moderation = moderation
        self.translation = translation
        self.contentFilter = contentFilter
        self.legalConsent = legalConsent ?? LegalConsentStore(defaults: defaults)
        self.moderationUserID = moderationUserID
        self.defaults = defaults
        self.rebuildTranslationOnCloudChange = rebuildTranslationOnCloudChange
        self.preferredLanguage = defaults.string(forKey: LingoPreference.preferredLanguage)
            ?? Self.defaultLanguage()
        self.hasChosenPreferredLanguage = defaults.bool(forKey: LingoPreference.hasChosenPreferredLanguage)
        self.allowsCloudTranslation = Self.storedAllowsCloudTranslation(defaults)

        $currentUser
            .sink { [moderationUserID] profile in moderationUserID.set(profile?.id) }
            .store(in: &cancellables)
    }

    static func live() -> AppEnvironment {
        let supabase = SupabaseConfig.fromBundle()
        let caches = LocalCacheHandle()
        let stack = LiveSupabaseStack.make(config: supabase) {
            await caches.clear()
        }
        let allowsCloud = storedAllowsCloudTranslation(.standard)
        let translation = makeTranslation(
            allowsCloud: allowsCloud,
            auth: stack.auth,
            supabase: supabase
        )

        let userIDs = ModerationUserID()
        let tables: any ModerationTableClient = supabase != nil
            ? BackendModerationTables(backend: stack.backend)
            : UnavailableModerationTables()
        let moderation = ModerationCoordinator(
            tables: tables,
            currentUserId: { userIDs.get() }
        )

        let env = AppEnvironment(
            auth: stack.auth,
            backend: stack.backend,
            crypto: stack.crypto,
            moderation: moderation,
            translation: translation,
            moderationUserID: userIDs
        )
        caches.clear = { [weak env] in
            await env?.translation.cache.removeAll()
        }
        return env
    }

    static func makeTranslation(
        allowsCloud: Bool,
        auth: AuthService,
        supabase: SupabaseConfig? = SupabaseConfig.fromBundle()
    ) -> TranslationModule.Components {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = allowsCloud
        return TranslationModule.make(
            supabase: supabase,
            accessToken: { try await auth.accessToken() },
            policy: policy,
            allowCloudOverride: allowsCloud
        )
    }

    var translationBridge: TranslationSessionBridge {
        translation.sessionBridge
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
        if currentUser != nil {
            try? await backend.updatePreferredLanguage(normalized)
        }
    }

    func setAllowsCloudTranslation(_ allowed: Bool) {
        guard allowed != allowsCloudTranslation else { return }
        defaults.set(allowed, forKey: LingoPreference.allowsCloudTranslation)
        if rebuildTranslationOnCloudChange {
            translation = Self.makeTranslation(allowsCloud: allowed, auth: auth)
        } else {
            let router = translation.router
            Task { await router.setAllowCloudFallback(allowed) }
        }
        allowsCloudTranslation = allowed
    }

    /// 登录后采用服务器上的偏好语言，不再写回，避免把另一台设备的选择覆盖掉。
    func applyRemotePreferredLanguage(_ code: String) {
        let normalized = LanguageCode.normalize(code)
        guard AppLanguage(code: normalized) != nil else { return }
        preferredLanguage = normalized
        defaults.set(normalized, forKey: LingoPreference.preferredLanguage)
        if !hasChosenPreferredLanguage {
            hasChosenPreferredLanguage = true
            defaults.set(true, forKey: LingoPreference.hasChosenPreferredLanguage)
        }
    }

    func signOut() async {
        try? await auth.signOut()
        await translation.cache.removeAll()
        currentUser = nil
    }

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
