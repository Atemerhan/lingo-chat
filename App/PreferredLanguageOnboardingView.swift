import SwiftUI

/// 首启：先选偏好语言，再进入登录和聊天。之后在设置里改，打开的聊天会在本机重译。
struct PreferredLanguageOnboardingView: View {
    @EnvironmentObject private var env: AppEnvironment

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("onboarding.language.title")
                .font(.largeTitle.bold())
                .padding(.horizontal)
            Text("onboarding.language.subtitle")
                .foregroundStyle(.secondary)
                .padding(.horizontal)
            List(AppLanguage.allCases) { language in
                Button {
                    Task { await env.setPreferredLanguage(language.code) }
                } label: {
                    Text(language.nativeName)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(language.nativeName))
            }
            .listStyle(.insetGrouped)
        }
        .padding(.top, 24)
    }
}

#if DEBUG
#Preview("Onboarding") {
    PreferredLanguageOnboardingView()
        .environmentObject(AppEnvironment.preview(hasChosenLanguage: false, signedIn: false))
}
#endif
