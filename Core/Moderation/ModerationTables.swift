// Owner: ahi
//
// Low-level reports / blocks access. koki owns `BackendClient` and the SQL.
// This protocol mirrors the methods koki is adding there. All report and block
// *policy* stays in `ModerationCoordinator` (this module). Do not move it into
// the backend client.
//
// NOT MERGED YET. As of this change, `BackendClient` does not expose these
// methods, so `AppEnvironment.live()` uses `UnavailableModerationTables`.
// When koki's branch lands, wire `BackendClient` through this protocol
// (extension or a few-line adapter in `AppEnvironment`) and delete the
// unavailable placeholder. Expected signatures:
//
//     func insertReport(_ draft: ReportDraft) async throws
//     func insertBlock(blockedId: String) async throws
//     func deleteBlock(blockedId: String) async throws
//     func listBlocks() async throws -> [BlockRow]
//
// Account deletion is separate: kohi's settings call `BackendClient.deleteAccount()`,
// which should run the `public.delete_my_account()` RPC. This module does not own that method.
import Foundation

/// One insert into `public.reports`.
///
/// Column names (koki's draft, not merged):
/// `reporter_id`, `reported_id`, `message_id`, `reason`, `plaintext_evidence`, `created_at`.
/// `reporter_id` and `created_at` can be filled by the database (`auth.uid()`, `now()`).
/// This type encodes only real columns. `details` is optional reporter context and is
/// **not** a column today, so it is intentionally left out of `encode(to:)`.
/// `plaintext_evidence` must be the decrypted original text exactly — no wrapper.
struct ReportDraft: Equatable, Sendable, Encodable {
    var reporterId: String?
    var reportedId: String
    var messageId: String?
    /// `ReportReason.rawValue`: harassment, sexualContent, scam, hate, other.
    var reason: String
    /// Maps to `reports.plaintext_evidence`.
    var plaintextEvidence: String?
    /// Not stored until koki adds a column. Kept so the sheet's optional note is not discarded in memory/tests.
    var details: String?

    enum CodingKeys: String, CodingKey {
        case reporterId = "reporter_id"
        case reportedId = "reported_id"
        case messageId = "message_id"
        case reason
        case plaintextEvidence = "plaintext_evidence"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(reporterId, forKey: .reporterId)
        try container.encode(reportedId, forKey: .reportedId)
        try container.encodeIfPresent(messageId, forKey: .messageId)
        try container.encode(reason, forKey: .reason)
        try container.encodeIfPresent(plaintextEvidence, forKey: .plaintextEvidence)
    }
}

/// One row from `public.blocks` for the signed-in blocker.
/// Columns: `blocker_id` (session), `blocked_id`, `created_at`.
struct BlockRow: Codable, Equatable, Sendable {
    var blockedId: String
    var createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case blockedId = "blocked_id"
        case createdAt = "created_at"
    }
}

protocol ModerationTableClient: Sendable {
    func insertReport(_ draft: ReportDraft) async throws
    /// Insert `(auth.uid(), blockedId)`. Duplicate primary key should be treated as success by the caller; the coordinator also checks `listBlocks()` first.
    func insertBlock(blockedId: String) async throws
    /// Delete the current user's block row. Deleting a row that is already gone should succeed.
    func deleteBlock(blockedId: String) async throws
    /// Blocks where `blocker_id` is the signed-in user. RLS enforces the same filter.
    func listBlocks() async throws -> [BlockRow]
}

/// Bridges `ModerationCoordinator` onto `BackendClient` once Supabase is configured.
struct BackendModerationTables: ModerationTableClient {
    let backend: BackendClient

    func insertReport(_ draft: ReportDraft) async throws {
        _ = try await backend.insertReport(
            BackendReportDraft(
                reportedUserId: draft.reportedId,
                messageId: draft.messageId,
                reason: draft.reason,
                plaintextEvidence: draft.plaintextEvidence
            )
        )
    }

    func insertBlock(blockedId: String) async throws {
        _ = try await backend.insertBlock(blockedUserId: blockedId)
    }

    func deleteBlock(blockedId: String) async throws {
        try await backend.deleteBlock(blockedUserId: blockedId)
    }

    func listBlocks() async throws -> [BlockRow] {
        let rows = try await backend.listBlocks()
        return rows.map { BlockRow(blockedId: $0.blockedId, createdAt: $0.createdAt) }
    }
}

/// Used when Supabase is not configured in `Info.plist`.
struct UnavailableModerationTables: ModerationTableClient {
    func insertReport(_ draft: ReportDraft) async throws {
        throw ModerationError.tablesUnavailable
    }

    func insertBlock(blockedId: String) async throws {
        throw ModerationError.tablesUnavailable
    }

    func deleteBlock(blockedId: String) async throws {
        throw ModerationError.tablesUnavailable
    }

    func listBlocks() async throws -> [BlockRow] {
        throw ModerationError.tablesUnavailable
    }
}

enum Blocklist {
    /// Conversations whose peer is on the block list are hidden.
    /// Messaging itself is denied by koki's RLS (`blocks`); this is the client-side list filter.
    static func visibleConversations(
        _ conversations: [Conversation],
        blockedIds: Set<String>
    ) -> [Conversation] {
        conversations.filter { !blockedIds.contains($0.peer.id) }
    }
}
