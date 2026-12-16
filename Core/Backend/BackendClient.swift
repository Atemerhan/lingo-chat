// Owner: koki — Supabase 后端（Auth / Postgres / Realtime）
//
// 实现见 `SupabaseAuthService` / `SupabaseBackendClient`（`AppEnvironment.live()` 在有配置时换上）。
// 表结构见 supabase/migrations。
//
// 拉黑和举报只提供和表行对应的薄读写。产品流程（内容过滤、同意页、举报弹窗）在
// Core/Moderation，由另一个分支实现，这里不要把那些规则写进来。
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

/// `blocks` 表的一行。`blockerId` 永远是当前登录用户（RLS 也这样限制）。
struct BlockRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String { "\(blockerId)/\(blockedId)" }
    let blockerId: String
    let blockedId: String
    let createdAt: Date
}

/// 写入 `reports` 的字段。`reporter_id` 由服务端会话决定，不放在这里，避免冒充。
struct BackendReportDraft: Codable, Equatable, Sendable {
    var reportedUserId: String
    var messageId: String?
    var reason: String
    /// 对应 `reports.plaintext_evidence`。举报人本地解密后自愿附上，可以为空。
    var plaintextEvidence: String?
}

/// `reports` 表的一行。
struct ReportRecord: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let reporterId: String
    let reportedUserId: String
    let messageId: String?
    let reason: String
    let plaintextEvidence: String?
    let createdAt: Date
}

protocol AuthService: Sendable {
    /// 用 Sign in with Apple 拿到的 identity token 换 Supabase 会话，并创建或读取 profile。
    /// `displayName` 只在首次建档（或现有名字仍是占位）时写入。`preferredLanguage` 只在首次建档时写入。
    /// 同时会生成或读取本机 X25519 密钥，并把公钥写进 `profiles.public_key`。
    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        preferredLanguage: String?
    ) async throws -> UserProfile
    func signOut() async throws
    func currentUser() async -> UserProfile?
    /// 给 CloudTranslator 调 Edge Function 用。
    func accessToken() async throws -> String?
}

protocol BackendClient: Sendable {
    func updatePreferredLanguage(_ code: String) async throws
    func uploadPublicKey(_ key: PublicKeyBundle) async throws
    func conversations() async throws -> [Conversation]
    /// 按对方的用户 id 查找或创建一对一会话（`user_a < user_b`，已存在则直接返回）。
    /// 邀请链接 / 用户名搜索的界面仍是 TODO(kohi)。
    func startConversation(withUserId userId: String) async throws -> Conversation
    func messages(in conversationId: String, before: Date?, limit: Int) async throws -> [EncryptedMessage]
    func send(_ payload: EncryptedPayload, to conversationId: String) async throws -> EncryptedMessage
    /// Realtime 订阅新消息。
    func messageStream(conversationId: String) -> AsyncThrowingStream<EncryptedMessage, Error>
    /// 永久删除当前登录账号。调用 `delete_my_account`，然后退出登录，并清掉本机私钥和本地缓存。
    /// 设置页调用的就是这个方法（`backend.deleteAccount()`）。服务器上的密文本来也会在保留期后被清掉。
    func deleteAccount() async throws

    /// `blocks` 增 / 删 / 查。只动行，不决定何时拉黑。
    func insertBlock(blockedUserId: String) async throws -> BlockRecord
    func deleteBlock(blockedUserId: String) async throws
    func listBlocks() async throws -> [BlockRecord]

    /// `reports` 增 / 删 / 查。当前 RLS 只有 insert：`listReports` 对登录用户是空列表，
    /// `deleteReport` 删不到行。审核用 service role。这里不改变这个策略。
    func insertReport(_ draft: BackendReportDraft) async throws -> ReportRecord
    func deleteReport(id: String) async throws
    func listReports() async throws -> [ReportRecord]
}

enum BackendError: Error, Equatable {
    case notImplemented
    case notSignedIn
    case notConfigured
    case invalidIdentifier
    case peerNotFound
    case requestFailed(String)
}

extension BackendError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .notImplemented:
            return "This action is not available yet."
        case .notSignedIn:
            return "Sign in required."
        case .notConfigured:
            return "Supabase is not configured."
        case .invalidIdentifier:
            return "That id is not valid."
        case .peerNotFound:
            return "No profile exists for that user yet."
        case .requestFailed(let message):
            return message
        }
    }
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

/// 没有 Supabase 配置时的占位，保证工程能编译、DEBUG 能进界面。
struct UnimplementedAuthService: AuthService {
    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        preferredLanguage: String?
    ) async throws -> UserProfile {
        throw BackendError.notImplemented
    }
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
    func insertBlock(blockedUserId: String) async throws -> BlockRecord { throw BackendError.notImplemented }
    func deleteBlock(blockedUserId: String) async throws { throw BackendError.notImplemented }
    func listBlocks() async throws -> [BlockRecord] { throw BackendError.notImplemented }
    func insertReport(_ draft: BackendReportDraft) async throws -> ReportRecord { throw BackendError.notImplemented }
    func deleteReport(id: String) async throws { throw BackendError.notImplemented }
    func listReports() async throws -> [ReportRecord] { throw BackendError.notImplemented }
}
