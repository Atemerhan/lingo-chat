// Owner: kohi（界面）；语言/翻译相关条目由 zhasi 维护，隐私/拉黑/删除账号由 ahi 维护。
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showClearedConfirmation = false
    @State private var confirmDelete = false
    @State private var privacyError: String?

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

            Section("settings.section.translation") {
                Button("settings.clearTranslationCache") {
                    Task {
                        await env.translation.cache.removeAll()
                        showClearedConfirmation = true
                    }
                }
                // TODO(zhasi): "下载离线语言包"（iOS 18 用 TranslationSession.prepareTranslation()），
                // 下载后调用 env.translation.router.resetAvailabilityCache()。
                #if DEBUG
                NavigationLink("settings.translationPlayground") { TranslationPlaygroundView() }
                #endif
            }

            Section {
                Toggle("settings.cloudTranslation", isOn: Binding(
                    get: { env.allowCloudTranslation },
                    set: { env.setAllowCloudTranslation($0) }
                ))
            } footer: {
                Text("settings.cloudTranslation.footer")
            }

            Section("settings.section.privacy") {
                NavigationLink("settings.blockedUsers") { BlockedUsersView() }
                Link("settings.privacyPolicy", destination: LegalLinks.privacyPolicy)
                Link("settings.terms", destination: LegalLinks.termsOfUse)
                if let mailto = LegalLinks.supportMailto {
                    Link(LegalLinks.supportEmail, destination: mailto)
                } else {
                    LabeledContent("settings.supportEmail", value: LegalLinks.supportEmail)
                }
                Button("settings.deleteAccount", role: .destructive) {
                    confirmDelete = true
                }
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
        .alert("settings.deleteAccount", isPresented: $confirmDelete) {
            Button("settings.deleteAccount.confirm", role: .destructive) {
                Task { await deleteAccount() }
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("settings.deleteAccount.message")
        }
        .alert("common.error", isPresented: Binding(
            get: { privacyError != nil },
            set: { if !$0 { privacyError = nil } }
        )) {
            Button("common.ok") { privacyError = nil }
        } message: {
            Text(privacyError ?? "")
        }
    }

    private func deleteAccount() async {
        do {
            try await env.deleteAccount()
        } catch {
            privacyError = error.localizedDescription
        }
    }
}
