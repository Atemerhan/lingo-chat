// Owner: zhasi — 组装翻译模块（App 启动时调用一次）。
import Foundation

@MainActor
enum TranslationModule {
    struct Components {
        let translator: MessageTranslator
        let cache: TranslationCache
        let router: TranslationRouter
        /// 需要挂到 `TranslationHostView` 上，整个 App 生命周期内存在。
        let sessionBridge: TranslationSessionBridge
    }

    private static var maintenanceTask: Task<Void, Never>?

    static func make(
        supabase: SupabaseConfig?,
        accessToken: @escaping AccessTokenProvider,
        policy: TranslationRoutingPolicy = .default,
        allowCloudOverride: Bool? = nil
    ) -> Components {
        let cache: TranslationCache
        if let container = try? SwiftDataTranslationCache.makeContainer() {
            cache = SwiftDataTranslationCache(modelContainer: container)
        } else {
            cache = InMemoryTranslationCache()
        }

        maintenanceTask?.cancel()
        maintenanceTask = TranslationCacheMaintenance.start {
            await cache.evictExpired(now: Date())
        }

        let sessionBridge = TranslationSessionBridge()
        let onDevice: TranslationService = OnDeviceTranslator(bridge: sessionBridge)
        let availability: OnDeviceAvailabilityChecking = AppleLanguageAvailabilityChecker()

        let cloud: TranslationService? = supabase
            .flatMap { CloudTranslatorConfiguration(supabaseURL: $0.url, anonKey: $0.anonKey) }
            .flatMap { try? CloudTranslator(configuration: $0, accessToken: accessToken) }

        // 用户设置覆盖策略里的云端开关。键名见 `TranslationSettings.allowCloudTranslationKey`。
        var resolvedPolicy = policy
        resolvedPolicy.allowCloudFallback = allowCloudOverride ?? TranslationSettings.allowCloudTranslation()

        let router = TranslationRouter(availability: availability, policy: resolvedPolicy)
        let translator = TranslationCoordinator(
            cache: cache,
            router: router,
            onDevice: onDevice,
            cloud: cloud
        )
        return Components(
            translator: translator,
            cache: cache,
            router: router,
            sessionBridge: sessionBridge
        )
    }
}
