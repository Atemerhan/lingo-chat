import Combine
import Foundation
import SwiftUI

/// 依赖容器。各模块负责人把占位实现换成真实实现即可，界面层不用改。
@MainActor
final class AppEnvironment: ObservableObject {
    let auth: AuthService
    let backend: BackendClient
    let crypto: MessageCrypto
    let moderation: ModerationService
    var translation: TranslationModule.Components
    let contentFilter: any ObjectionableContentFiltering
    let legalConsent: LegalConsentStore

    @Published var currentUser: UserProfile?
    @Published private(set) var preferredLanguage: String

    private static let preferredLanguageKey = "preferredLanguage"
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
        moderationUserID: ModerationUserID = ModerationUserID()
    ) {
        self.auth = auth
        self.backend = backend
        self.crypto = crypto
        self.moderation = moderation
        self.translation = translation
        self.contentFilter = contentFilter
        self.legalConsent = legalConsent ?? LegalConsentStore()
        self.moderationUserID = moderationUserID
        self.preferredLanguage = UserDefaults.standard.string(forKey: Self.preferredLanguageKey)
            ?? Self.defaultLanguage()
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
        let translation = TranslationModule.make(
            supabase: supabase,
            accessToken: { try await stack.auth.accessToken() }
        )
        let cache = translation.cache
        caches.clear = { await cache.removeAll() }

        let userIDs = ModerationUserID()
        let tables: any ModerationTableClient = supabase != nil
            ? BackendModerationTables(backend: stack.backend)
            : UnavailableModerationTables()
        let moderation = ModerationCoordinator(
            tables: tables,
            currentUserId: { userIDs.get() }
        )
        return AppEnvironment(
            auth: stack.auth,
            backend: stack.backend,
            crypto: stack.crypto,
            moderation: moderation,
            translation: translation,
            moderationUserID: userIDs
        )
    }

    var translationBridge: TranslationSessionBridge {
        translation.sessionBridge
    }

    func setPreferredLanguage(_ code: String) async {
        let normalized = LanguageCode.normalize(code)
        guard normalized != preferredLanguage else { return }
        preferredLanguage = normalized
        UserDefaults.standard.set(normalized, forKey: Self.preferredLanguageKey)
        currentUser?.preferredLanguage = normalized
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
        await translation.cache.removeAll()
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
