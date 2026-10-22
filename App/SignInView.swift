// Owner: koki（登录流程）/ kohi（界面）
import AuthenticationServices
import CryptoKit
import SwiftUI

struct SignInView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var rawNonce = SignInView.randomNonce()
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "character.bubble")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("signin.title").font(.largeTitle.bold())
            Text("signin.subtitle")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()

            SignInWithAppleButton(.signIn) { request in
                rawNonce = SignInView.randomNonce()
                request.requestedScopes = [.fullName]
                request.nonce = SignInView.sha256(rawNonce)
            } onCompletion: { result in
                Task { await handle(result) }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: 50)

            #if DEBUG
            Button("signin.debugSkip") {
                env.currentUser = UserProfile(
                    id: "debug-user",
                    displayName: "Debug",
                    preferredLanguage: env.preferredLanguage,
                    publicKey: nil
                )
            }
            .font(.footnote)
            #endif

            if let errorMessage {
                Text(errorMessage).font(.footnote).foregroundStyle(.red)
            }
            Link("settings.privacyPolicy", destination: LegalLinks.privacyPolicy).font(.footnote)
        }
        .padding(32)
    }

    private func handle(_ result: Result<ASAuthorization, Error>) async {
        do {
            let authorization = try result.get()
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8)
            else { return }
            var profile = try await env.auth.signInWithApple(
                idToken: idToken,
                rawNonce: rawNonce,
                displayName: Self.personName(credential.fullName),
                preferredLanguage: env.preferredLanguage
            )
            // 登录实现里已经上传公钥；这里再对一次，避免 Keychain 里的钥匙和 profile 不一致。
            if let localKey = try? await env.crypto.localPublicKey(),
               profile.publicKey?.publicKey != localKey.publicKey {
                let bundle = PublicKeyBundle(userId: profile.id, publicKey: localKey.publicKey)
                try await env.backend.uploadPublicKey(bundle)
                profile.publicKey = bundle
            }
            env.applyRemotePreferredLanguage(profile.preferredLanguage)
            env.currentUser = profile
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func personName(_ components: PersonNameComponents?) -> String? {
        guard let components else { return nil }
        let formatted = PersonNameComponentsFormatter().string(from: components)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return formatted.isEmpty ? nil : formatted
    }

    static func randomNonce(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in charset.randomElement(using: &generator)! })
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
