// Owner: ahi — 举报 / 拉黑 / 法律链接（App Store 审核指南 1.2）
//
// 端到端加密下服务器看不到消息正文。举报一条消息时，由举报人设备把解密后的原文
// 写入 `reports.plaintext_evidence`，并在举报页明确告知用户。
// 拉黑后的“发不出消息”由 koki 的 `blocks` RLS 保证；本模块维护名单并让界面过滤会话。
// 在线状态目前没有客户端实现，隐藏在线状态需由服务端按 `blocks` 执行（见 README）。
import Foundation

enum ReportReason: String, CaseIterable, Codable, Identifiable, Sendable {
    case harassment
    case sexualContent
    case scam
    case hate
    case other

    var id: String { rawValue }

    /// `Localizable.strings` 键。
    var localizationKey: String { "report.reason.\(rawValue)" }
}

struct ReportRequest: Equatable, Sendable {
    let reportedUserId: String
    let messageId: String?
    let reason: ReportReason
    /// 解密后的原文。举报某条消息时必填，写入 `plaintext_evidence`。
    let messagePlaintext: String?
    /// 可选补充说明。当前 `reports` 表没有这一列，不会写进密文表；见 `ReportDraft`。
    let details: String?
}

protocol ModerationService: Sendable {
    func report(_ request: ReportRequest) async throws
    func block(userId: String) async throws
    func unblock(userId: String) async throws
    func blockedUserIds() async throws -> Set<String>
}

enum ModerationError: Error, Equatable, LocalizedError {
    case invalidUserId
    case missingPlaintextEvidence
    case cannotBlockSelf
    case tablesUnavailable
    case accountDeletionUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidUserId:
            return String(localized: "moderation.error.invalidUser")
        case .missingPlaintextEvidence:
            return String(localized: "moderation.error.missingEvidence")
        case .cannotBlockSelf:
            return String(localized: "moderation.error.cannotBlockSelf")
        case .tablesUnavailable:
            return String(localized: "moderation.error.unavailable")
        case .accountDeletionUnavailable:
            return String(localized: "moderation.error.deleteUnavailable")
        }
    }
}

/// Report / block policy. Talks to Postgres only through `ModerationTableClient`.
struct ModerationCoordinator<Tables: ModerationTableClient>: ModerationService {
    private let tables: Tables
    private let currentUserId: @Sendable () -> String?

    init(
        tables: Tables,
        currentUserId: @escaping @Sendable () -> String? = { nil }
    ) {
        self.tables = tables
        self.currentUserId = currentUserId
    }

    func report(_ request: ReportRequest) async throws {
        let reportedId = request.reportedUserId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reportedId.isEmpty else { throw ModerationError.invalidUserId }

        let messageId = request.messageId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasMessage = messageId.map { !$0.isEmpty } ?? false
        let evidence = request.messagePlaintext?.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasMessage {
            guard let evidence, !evidence.isEmpty else { throw ModerationError.missingPlaintextEvidence }
        }

        let details = request.details?.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = ReportDraft(
            reporterId: currentUserId(),
            reportedId: reportedId,
            messageId: hasMessage ? messageId : nil,
            reason: request.reason.rawValue,
            plaintextEvidence: (evidence?.isEmpty == false) ? evidence : nil,
            details: (details?.isEmpty == false) ? details : nil
        )
        try await tables.insertReport(draft)
    }

    func block(userId: String) async throws {
        let blockedId = try validated(userId)
        if let me = currentUserId(), me == blockedId {
            throw ModerationError.cannotBlockSelf
        }
        let existing = try await tables.listBlocks()
        if existing.contains(where: { $0.blockedId == blockedId }) { return }
        try await tables.insertBlock(blockedId: blockedId)
    }

    func unblock(userId: String) async throws {
        let blockedId = try validated(userId)
        try await tables.deleteBlock(blockedId: blockedId)
    }

    func blockedUserIds() async throws -> Set<String> {
        Set(try await tables.listBlocks().map(\.blockedId))
    }

    private func validated(_ userId: String) throws -> String {
        let trimmed = userId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ModerationError.invalidUserId }
        return trimmed
    }
}

/// Thread-safe user id for the moderation coordinator. `AppEnvironment` publishes into it.
final class ModerationUserID: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func get() -> String? { lock.withLock { value } }

    func set(_ value: String?) { lock.withLock { self.value = value } }
}

enum LegalLinks {
    /// Placeholder until the policy is hosted. Use the same URL in App Store Connect.
    static let privacyPolicy = URL(string: "https://example.com/privacy")!
    /// Placeholder until the EULA is hosted. Use the same URL in App Store Connect.
    static let termsOfUse = URL(string: "https://example.com/terms")!
    /// Replace before release. Not a real inbox.
    static let supportEmail = "[SUPPORT_EMAIL]"
    static let appName = "[APP_NAME]"
    static let cloudTranslationVendor = "[CLOUD_TRANSLATION_VENDOR]"

    static var supportMailto: URL? {
        guard supportEmail.contains("@"), !supportEmail.contains("[") else { return nil }
        return URL(string: "mailto:\(supportEmail)")
    }
}

/// koki is adding `AuthService.deleteAccount()` → RPC `public.delete_my_account()`.
/// That method is not on the protocol yet. This client is the seam Settings calls.
protocol AccountDeletionClient: Sendable {
    func deleteAccount() async throws
}

struct UnavailableAccountDeletionClient: AccountDeletionClient {
    func deleteAccount() async throws {
        throw ModerationError.accountDeletionUnavailable
    }
}
