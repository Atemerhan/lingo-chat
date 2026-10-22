import SwiftUI

struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        Group {
            if env.currentUser == nil {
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
            // 端侧翻译会话的隐形宿主（iOS 18+），必须在整个 App 生命周期内存在。
            if #available(iOS 18.0, *), let bridge = env.translationBridge {
                TranslationHostView(bridge: bridge)
            }
        }
    }
}
