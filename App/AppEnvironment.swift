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
    let translation: TranslationModule.Components
    let contentFilter: any ObjectionableContentFiltering
    let legalConsent: LegalConsentStore
    let accountDeletion: any AccountDeletionClient

    @Published var currentUser: UserProfile?
    @Published private(set) var preferredLanguage: String
    /// User-facing switch for the cloud-translation exception. Applied on next launch.
    @Published private(set) var allowCloudTranslation: Bool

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
        legalConsent: LegalConsentStore = LegalConsentStore(),
        accountDeletion: any AccountDeletionClient = UnavailableAccountDeletionClient(),
        moderationUserID: ModerationUserID = ModerationUserID()
    ) {
        self.auth = auth
        self.backend = backend
        self.crypto = crypto
        self.moderation = moderation
        self.translation = translation
        self.contentFilter = contentFilter
        self.legalConsent = legalConsent
        self.accountDeletion = accountDeletion
        self.moderationUserID = moderationUserID
        self.preferredLanguage = UserDefaults.standard.string(forKey: Self.preferredLanguageKey)
            ?? Self.defaultLanguage()
        self.allowCloudTranslation = CloudTranslationPreference.isAllowed()
        $currentUser
            .sink { [moderationUserID] profile in moderationUserID.set(profile?.id) }
            .store(in: &cancellables)
    }

    static func live() -> AppEnvironment {
        let supabase = SupabaseConfig.fromBundle()
        let auth: AuthService = UnimplementedAuthService()       // TODO(koki)
        var routing = TranslationRoutingPolicy.default
        routing.allowCloudFallback = CloudTranslationPreference.isAllowed()
        let translation = TranslationModule.make(
            supabase: supabase,
            accessToken: { try await auth.accessToken() },
            policy: routing
        )
        // TODO(koki): replace both placeholders once BackendClient has
        // insertReport / insertBlock / deleteBlock / listBlocks and AuthService
        // has deleteAccount(). Contract: Core/Moderation/README.md.
        let userIDs = ModerationUserID()
        let moderation = ModerationCoordinator(
            tables: UnavailableModerationTables(),
            currentUserId: { userIDs.get() }
        )
        return AppEnvironment(
            auth: auth,
            backend: UnimplementedBackendClient(),               // TODO(koki)
            crypto: UnimplementedMessageCrypto(),                // TODO(koki)
            moderation: moderation,
            translation: translation,
            moderationUserID: userIDs,
            accountDeletion: UnavailableAccountDeletionClient()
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

    func setAllowCloudTranslation(_ allowed: Bool) {
        allowCloudTranslation = allowed
        CloudTranslationPreference.setAllowed(allowed)
    }

    func signOut() async {
        try? await auth.signOut()
        await translation.cache.removeAll()   // 译文是明文，退出登录时清掉
        currentUser = nil
    }

    /// Calls koki's delete-account RPC via `AccountDeletionClient`, then drops local consent and the translation cache.
    func deleteAccount() async throws {
        try await accountDeletion.deleteAccount()
        legalConsent.reset()
        await signOut()
    }

    /// 首次启动：用系统语言里第一个受支持的语言。
    nonisolated static func defaultLanguage(preferred: [String] = Locale.preferredLanguages) -> String {
        for identifier in preferred {
            if let language = AppLanguage(code: identifier) { return language.code }
        }
        return AppLanguage.english.code
    }
}
