// Owner: kohi（界面）；语言/翻译相关条目由 zhasi 维护，隐私/拉黑/删除账号由 ahi 维护。
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showClearedConfirmation = false
    /// 默认开。持久化键是 `TranslationSettings.allowCloudTranslationKey`（`allowCloudTranslation`）。
    @State private var allowCloudTranslation = TranslationSettings.allowCloudTranslation()

    var body: some View {
        Form {
            Section {
                Picker("settings.preferredLanguage", selection: Binding(
                    get: { env.preferredLanguage },
                    set: { newValue in Task { await env.setPreferredLanguage(newValue) } }
                )) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.nativeName).tag(language.code)
                    }
                }
            } footer: {
                Text("settings.preferredLanguage.footer")
            }

            Section {
                Toggle("settings.allowCloudTranslation", isOn: Binding(
                    get: { allowCloudTranslation },
                    set: { newValue in
                        allowCloudTranslation = newValue
                        TranslationSettings.setAllowCloudTranslation(newValue)
                        Task { await env.translation.router.setAllowCloudFallback(newValue) }
                    }
                ))
                NavigationLink("settings.offlinePacks") {
                    OfflineLanguagePacksView()
                }
                Button("settings.clearTranslationCache") {
                    Task {
                        await env.translation.cache.removeAll()
                        showClearedConfirmation = true
                    }
                }
                #if DEBUG
                NavigationLink("settings.translationPlayground") { TranslationPlaygroundView() }
                #endif
            } header: {
                Text("settings.section.translation")
            } footer: {
                Text("settings.allowCloudTranslation.footer")
            }

            Section("settings.section.privacy") {
                Link("settings.privacyPolicy", destination: LegalLinks.privacyPolicy)
                Link("settings.terms", destination: LegalLinks.termsOfUse)
                // TODO(ahi): 已拉黑用户列表、删除账号（审核指南 5.1.1(v) 要求）。
                Text("settings.blockedUsers").foregroundStyle(.secondary)
            }

            Section {
                Button("settings.signOut", role: .destructive) {
                    Task { await env.signOut() }
                }
            }
        }
        .navigationTitle("tab.settings")
        .alert("settings.cacheCleared", isPresented: $showClearedConfirmation) {
            Button("common.ok") {}
        }
    }
}
