// Owner: ahi — first-launch consent. kohi can present `LegalConsentView` or wrap
// chat UI in `LegalConsentGate`. Acceptance is stored on device and is required
// again when `LegalDocuments.version` changes.
import SwiftUI

enum LegalDocuments {
    /// Bump to re-prompt after a material terms or privacy change.
    static let version = "2026-10"
    static let storageKey = "legalConsent.acceptedVersion"
}

@MainActor
final class LegalConsentStore: ObservableObject {
    @Published private(set) var hasAcceptedCurrent: Bool
    let currentVersion: String
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard, currentVersion: String = LegalDocuments.version) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.hasAcceptedCurrent = defaults.string(forKey: LegalDocuments.storageKey) == currentVersion
    }

    func accept() {
        defaults.set(currentVersion, forKey: LegalDocuments.storageKey)
        hasAcceptedCurrent = true
    }

    func reset() {
        defaults.removeObject(forKey: LegalDocuments.storageKey)
        hasAcceptedCurrent = false
    }
}

/// Privacy control for the cloud-translation exception. Read at launch and applied
/// to `TranslationRoutingPolicy.allowCloudFallback`. Changing it takes effect the
/// next time the app starts, because the translation router copies the policy then.
enum CloudTranslationPreference {
    static let storageKey = "privacy.allowCloudTranslation"

    static func isAllowed(defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: storageKey) != nil else { return true }
        return defaults.bool(forKey: storageKey)
    }

    static func setAllowed(_ allowed: Bool, defaults: UserDefaults = .standard) {
        defaults.set(allowed, forKey: storageKey)
    }
}

struct LegalConsentView: View {
    @ObservedObject var consent: LegalConsentStore

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 12)
            Text("consent.title")
                .font(.largeTitle.bold())
            Text("consent.body")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Link(destination: LegalLinks.termsOfUse) {
                    Label("consent.terms", systemImage: "doc.text")
                }
                Link(destination: LegalLinks.privacyPolicy) {
                    Label("consent.privacy", systemImage: "hand.raised")
                }
                supportRow
            }
            .font(.body)
            Spacer()
            Button("consent.agree") {
                consent.accept()
            }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
        }
        .padding(24)
    }

    @ViewBuilder private var supportRow: some View {
        if let mailto = LegalLinks.supportMailto {
            Link(destination: mailto) {
                Label(LegalLinks.supportEmail, systemImage: "envelope")
            }
        } else {
            Label {
                Text("\(Text("settings.supportEmail")): \(LegalLinks.supportEmail)")
            } icon: {
                Image(systemName: "envelope")
            }
            .foregroundStyle(.secondary)
        }
    }
}

/// Presents consent until the current terms and privacy policy are accepted.
struct LegalConsentGate<Content: View>: View {
    @ObservedObject var consent: LegalConsentStore
    @ViewBuilder var content: () -> Content

    var body: some View {
        if consent.hasAcceptedCurrent {
            content()
        } else {
            LegalConsentView(consent: consent)
        }
    }
}
