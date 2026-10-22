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
                TabView {
                    NavigationStack { ConversationListView() }
                        .tabItem { Label("tab.chats", systemImage: "bubble.left.and.bubble.right") }
                    NavigationStack { SettingsView() }
                        .tabItem { Label("tab.settings", systemImage: "gearshape") }
                }
            }
        }
        .background {
            // 端侧翻译会话的隐形宿主（iOS 18+），必须在整个 App 生命周期内存在。
            // 云端开关会重建翻译模块，id 变化时宿主跟着换桥。
            if #available(iOS 18.0, *), let bridge = env.translationBridge {
                TranslationHostView(bridge: bridge)
                    .id(ObjectIdentifier(bridge))
            }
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
