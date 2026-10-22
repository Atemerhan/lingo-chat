// Owner: zhasi — 组装翻译模块（App 启动时调用一次）。
import Foundation

@MainActor
enum TranslationModule {
    struct Components {
        let translator: MessageTranslator
        let cache: TranslationCache
        let router: TranslationRouter
        /// iOS 18+ 时是 `TranslationSessionBridge`，需要挂 `TranslationHostView`；更低版本为 nil。
        let sessionBridge: AnyObject?
    }

    static func make(
        supabase: SupabaseConfig?,
        accessToken: @escaping AccessTokenProvider,
        policy: TranslationRoutingPolicy = .default
    ) -> Components {
        let cache: TranslationCache
        if let container = try? SwiftDataTranslationCache.makeContainer() {
            cache = SwiftDataTranslationCache(modelContainer: container)
        } else {
            cache = InMemoryTranslationCache()
        }

        var onDevice: TranslationService?
        var availability: OnDeviceAvailabilityChecking?
        var bridge: AnyObject?
        if #available(iOS 18.0, *) {
            let sessionBridge = TranslationSessionBridge()
            bridge = sessionBridge
            onDevice = OnDeviceTranslator(bridge: sessionBridge)
            availability = AppleLanguageAvailabilityChecker()
        }

        let cloud: TranslationService? = supabase
            .flatMap { CloudTranslatorConfiguration(supabaseURL: $0.url, anonKey: $0.anonKey) }
            .flatMap { try? CloudTranslator(configuration: $0, accessToken: accessToken) }

        let router = TranslationRouter(availability: availability, policy: policy)
        let translator = TranslationCoordinator(
            cache: cache,
            router: router,
            onDevice: onDevice,
            cloud: cloud
        )
        return Components(translator: translator, cache: cache, router: router, sessionBridge: bridge)
    }
}
