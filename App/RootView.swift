import SwiftUI

struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        Group {
            if !env.hasChosenPreferredLanguage {
                PreferredLanguageOnboardingView()
            } else if env.currentUser == nil {
                SignInView()
            } else {
                LegalConsentGate(consent: env.legalConsent) {
                    TabView {
                        NavigationStack { ConversationListView() }
                            .tabItem { Label("tab.chats", systemImage: "bubble.left.and.bubble.right") }
                        NavigationStack { SettingsView() }
                            .tabItem { Label("tab.settings", systemImage: "gearshape") }
                    }
                }
            }
        }
        .background {
            // 端侧翻译会话的隐形宿主，必须在整个 App 生命周期内存在。
            // 云端开关重建翻译模块时，id 变化让宿主跟着换桥。
            TranslationHostView(bridge: env.translationBridge)
                .id(ObjectIdentifier(env.translationBridge))
        }
    }
}

#if DEBUG
#Preview("Language onboarding") {
    RootView()
        .environmentObject(AppEnvironment.preview(hasChosenLanguage: false, signedIn: false))
}

#Preview("Sign in") {
    RootView()
        .environmentObject(AppEnvironment.preview(hasChosenLanguage: true, signedIn: false))
}

#Preview("Chats") {
    RootView()
        .environmentObject(AppEnvironment.preview())
}
#endif
