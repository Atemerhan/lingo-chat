// Owner: kohi（界面）；语言/翻译相关条目由 zhasi 维护，隐私/拉黑由 ahi 维护。
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var showClearedConfirmation = false
    @State private var showDeleteAccountConfirm = false
    @State private var deleteError: String?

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
                    get: { env.allowsCloudTranslation },
                    set: { env.setAllowsCloudTranslation($0) }
                ))
            } footer: {
                Text("settings.allowCloudTranslation.footer")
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

            Section("settings.section.privacy") {
                Link("settings.privacyPolicy", destination: LegalLinks.privacyPolicy)
                Link("settings.terms", destination: LegalLinks.termsOfUse)
                // TODO(ahi): 已拉黑用户列表。
                Text("settings.blockedUsers").foregroundStyle(.secondary)
            }

            Section {
                Button("settings.signOut", role: .destructive) {
                    Task { await env.signOut() }
                }
            }

            Section {
                Button("settings.deleteAccount", role: .destructive) {
                    showDeleteAccountConfirm = true
                }
            } footer: {
                Text("settings.deleteAccount.footer")
            }
        }
        .navigationTitle("tab.settings")
        .alert("settings.cacheCleared", isPresented: $showClearedConfirmation) {
            Button("common.ok") {}
        }
        .alert("settings.deleteAccount.confirmTitle", isPresented: $showDeleteAccountConfirm) {
            Button("settings.deleteAccount.confirmButton", role: .destructive) {
                Task { await deleteAccount() }
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("settings.deleteAccount.confirmMessage")
        }
        .alert("common.error", isPresented: Binding(
            get: { deleteError != nil },
            set: { if !$0 { deleteError = nil } }
        )) {
            Button("common.ok") { deleteError = nil }
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func deleteAccount() async {
        do {
            try await env.deleteAccount()
        } catch {
            deleteError = userFacingMessage(for: error)
        }
    }
}

#if DEBUG
#Preview("Settings") {
    NavigationStack { SettingsView() }
        .environmentObject(AppEnvironment.preview())
}
#endif
