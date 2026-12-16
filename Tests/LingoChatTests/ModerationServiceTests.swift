import XCTest
@testable import LingoChat

final class ModerationServiceTests: XCTestCase {
    func testMessageReportStoresDecryptedOriginalAsPlaintextEvidence() async throws {
        let tables = MemoryModerationTables()
        let service = ModerationCoordinator(tables: tables, currentUserId: { "reporter-1" })

        try await service.report(ReportRequest(
            reportedUserId: " reported-9 ",
            messageId: " msg-1 ",
            reason: .scam,
            messagePlaintext: "  把验证码发我  ",
            details: "  asked for a code "
        ))

        let stored = await tables.snapshot()
        XCTAssertEqual(stored.reports.count, 1)
        XCTAssertEqual(stored.reports[0].reporterId, "reporter-1")
        XCTAssertEqual(stored.reports[0].reportedId, "reported-9")
        XCTAssertEqual(stored.reports[0].messageId, "msg-1")
        XCTAssertEqual(stored.reports[0].reason, "scam")
        XCTAssertEqual(stored.reports[0].plaintextEvidence, "把验证码发我")
        XCTAssertEqual(stored.reports[0].details, "asked for a code")
    }

    func testMessageReportMayOmitPlaintext() async throws {
        let tables = MemoryModerationTables()
        let service = ModerationCoordinator(tables: tables)
        try await service.report(ReportRequest(
            reportedUserId: "user",
            messageId: "m1",
            reason: .harassment,
            messagePlaintext: "   ",
            details: nil
        ))
        let stored = await tables.snapshot()
        XCTAssertEqual(stored.reports.count, 1)
        XCTAssertEqual(stored.reports[0].messageId, "m1")
        XCTAssertNil(stored.reports[0].plaintextEvidence)
        XCTAssertEqual(stored.reports[0].reason, "harassment")
    }

    func testUserReportAllowsMissingEvidence() async throws {
        let tables = MemoryModerationTables()
        let service = ModerationCoordinator(tables: tables)
        try await service.report(ReportRequest(
            reportedUserId: "user",
            messageId: nil,
            reason: .hate,
            messagePlaintext: nil,
            details: nil
        ))
        let stored = await tables.snapshot()
        XCTAssertEqual(stored.reports[0].reason, "hate")
        XCTAssertNil(stored.reports[0].plaintextEvidence)
        XCTAssertNil(stored.reports[0].messageId)
    }

    func testReportRejectsEmptyUserId() async {
        let service = ModerationCoordinator(tables: MemoryModerationTables())
        await XCTAssertThrowsErrorAsync({
            try await service.report(ReportRequest(
                reportedUserId: " ",
                messageId: nil,
                reason: .other,
                messagePlaintext: nil,
                details: nil
            ))
        }, .invalidUserId)
    }

    func testBlockIsIdempotentAndUnblockRemovesTheRow() async throws {
        let tables = MemoryModerationTables()
        let service = ModerationCoordinator(tables: tables, currentUserId: { "me" })

        try await service.block(userId: "peer")
        try await service.block(userId: " peer ")
        var ids = try await service.blockedUserIds()
        XCTAssertEqual(ids, ["peer"])
        let insertsAfterBlock = await tables.insertCount
        XCTAssertEqual(insertsAfterBlock, 1)

        try await service.unblock(userId: "peer")
        ids = try await service.blockedUserIds()
        XCTAssertTrue(ids.isEmpty)
        try await service.unblock(userId: "peer")
    }

    func testCannotBlockSelf() async {
        let tables = MemoryModerationTables()
        let service = ModerationCoordinator(tables: tables, currentUserId: { "me" })
        await XCTAssertThrowsErrorAsync({
            try await service.block(userId: "me")
        }, .cannotBlockSelf)
        let insertsAfterSelfBlock = await tables.insertCount
        XCTAssertEqual(insertsAfterSelfBlock, 0)
    }

    func testBlocklistHidesBlockedPeers() {
        let blockedPeer = UserProfile(id: "b", displayName: "Blocked", preferredLanguage: "en", publicKey: nil)
        let openPeer = UserProfile(id: "o", displayName: "Open", preferredLanguage: "kk", publicKey: nil)
        let conversations = [
            Conversation(id: "1", peer: blockedPeer, lastMessageAt: nil),
            Conversation(id: "2", peer: openPeer, lastMessageAt: nil),
        ]
        let visible = Blocklist.visibleConversations(conversations, blockedIds: ["b"])
        XCTAssertEqual(visible.map(\.id), ["2"])
    }

    func testReportDraftEncodesOnlyTableColumns() throws {
        let draft = ReportDraft(
            reporterId: "reporter",
            reportedId: "reported",
            messageId: nil,
            reason: ReportReason.sexualContent.rawValue,
            plaintextEvidence: "decrypted original",
            details: "do not encode this note"
        )
        let data = try JSONEncoder().encode(draft)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["reporter_id"] as? String, "reporter")
        XCTAssertEqual(object["reported_id"] as? String, "reported")
        XCTAssertEqual(object["reason"] as? String, "sexualContent")
        XCTAssertEqual(object["plaintext_evidence"] as? String, "decrypted original")
        XCTAssertNil(object["message_id"])
        XCTAssertNil(object["details"])
        XCTAssertFalse(object.keys.contains("details"))
    }

    func testUnavailableTablesThrow() async {
        let service = ModerationCoordinator(tables: UnavailableModerationTables())
        await XCTAssertThrowsErrorAsync({
            try await service.block(userId: "peer")
        }, .tablesUnavailable)
    }
}

private actor MemoryModerationTables: ModerationTableClient {
    private(set) var reports: [ReportDraft] = []
    private var blocks: [BlockRow] = []
    private(set) var insertCount = 0

    struct Snapshot: Sendable {
        var reports: [ReportDraft]
        var blocks: [BlockRow]
    }

    func snapshot() -> Snapshot {
        Snapshot(reports: reports, blocks: blocks)
    }

    func insertReport(_ draft: ReportDraft) async throws {
        reports.append(draft)
    }

    func insertBlock(blockedId: String) async throws {
        insertCount += 1
        blocks.append(BlockRow(blockedId: blockedId, createdAt: nil))
    }

    func deleteBlock(blockedId: String) async throws {
        blocks.removeAll { $0.blockedId == blockedId }
    }

    func listBlocks() async throws -> [BlockRow] {
        blocks
    }
}

func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> Void,
    _ expected: ModerationError,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        try await expression()
        XCTFail("Expected \(expected)", file: file, line: line)
    } catch let error as ModerationError {
        XCTAssertEqual(error, expected, file: file, line: line)
    } catch {
        XCTFail("Expected \(expected), got \(error)", file: file, line: line)
    }
}
