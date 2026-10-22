// Owner: koki — Supabase 后端（Auth / Postgres / Realtime）
//
// 这里只定义接口和模型。koki 实现时：
// - 在 project.yml 打开 supabase-swift 依赖；
// - 用 `SupabaseConfig` 创建 SupabaseClient；
// - 表结构见 supabase/migrations（koki 负责）。
import Foundation

struct UserProfile: Identifiable, Codable, Equatable, Sendable {
    let id: String
    var displayName: String
    /// BCP-47，对应 `profiles.preferred_language`，取值见 `AppLanguage`。
    var preferredLanguage: String
    var publicKey: PublicKeyBundle?
}

struct Conversation: Identifiable, Equatable, Sendable {
    let id: String
    var peer: UserProfile
    var lastMessageAt: Date?
}

/// 服务器上的一条消息：只有密文和元数据。
struct EncryptedMessage: Identifiable, Equatable, Sendable {
    let id: String
    let conversationId: String
    let senderId: String
    let payload: EncryptedPayload
    let createdAt: Date
}

protocol AuthService: Sendable {
    /// 用 Sign in with Apple 拿到的 identity token 换 Supabase 会话。
    func signInWithApple(idToken: String, rawNonce: String) async throws -> UserProfile
    func signOut() async throws
    func currentUser() async -> UserProfile?
    /// 给 CloudTranslator 调 Edge Function 用。
    func accessToken() async throws -> String?
}

protocol BackendClient: Sendable {
    func updatePreferredLanguage(_ code: String) async throws
    func uploadPublicKey(_ key: PublicKeyBundle) async throws
    func conversations() async throws -> [Conversation]
    /// 用对方的用户 id / 邀请码开启一对一会话。TODO(koki): 确定找人的方式（邀请链接？用户名？）。
    func startConversation(withUserId userId: String) async throws -> Conversation
    func messages(in conversationId: String, before: Date?, limit: Int) async throws -> [EncryptedMessage]
    func send(_ payload: EncryptedPayload, to conversationId: String) async throws -> EncryptedMessage
    /// Realtime 订阅新消息。
    func messageStream(conversationId: String) -> AsyncThrowingStream<EncryptedMessage, Error>
    /// 永久删除当前登录账号。
    /// TODO(koki): 实现删除账号。服务器上的消息只存密文，保留 30 天；删除账号时按这个策略清掉用户和密文。
    func deleteAccount() async throws
}

enum BackendError: Error, Equatable {
    case notImplemented
    case notSignedIn
    case notConfigured
}

/// 从 Info.plist 读取（值来自 Config/Secrets.xcconfig）。
struct SupabaseConfig: Sendable {
    let url: URL
    let anonKey: String

    static func fromBundle(_ bundle: Bundle = .main) -> SupabaseConfig? {
        guard let urlString = bundle.object(forInfoDictionaryKey: "SUPABASE_URL") as? String,
              let url = URL(string: urlString), url.scheme == "https",
              let key = bundle.object(forInfoDictionaryKey: "SUPABASE_ANON_KEY") as? String,
              !key.isEmpty
        else { return nil }
        return SupabaseConfig(url: url, anonKey: key)
    }
}

/// 占位实现。TODO(koki): 换成 SupabaseAuthService / SupabaseBackendClient。
struct UnimplementedAuthService: AuthService {
    func signInWithApple(idToken: String, rawNonce: String) async throws -> UserProfile { throw BackendError.notImplemented }
    func signOut() async throws {}
    func currentUser() async -> UserProfile? { nil }
    func accessToken() async throws -> String? { nil }
}

struct UnimplementedBackendClient: BackendClient {
    func updatePreferredLanguage(_ code: String) async throws { throw BackendError.notImplemented }
    func uploadPublicKey(_ key: PublicKeyBundle) async throws { throw BackendError.notImplemented }
    func conversations() async throws -> [Conversation] { [] }
    func startConversation(withUserId userId: String) async throws -> Conversation { throw BackendError.notImplemented }
    func messages(in conversationId: String, before: Date?, limit: Int) async throws -> [EncryptedMessage] { [] }
    func send(_ payload: EncryptedPayload, to conversationId: String) async throws -> EncryptedMessage {
        throw BackendError.notImplemented
    }
    func messageStream(conversationId: String) -> AsyncThrowingStream<EncryptedMessage, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func deleteAccount() async throws { throw BackendError.notImplemented }
}
