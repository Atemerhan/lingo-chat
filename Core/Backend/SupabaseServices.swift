// Owner: koki — Auth、会话、密文消息、以及 blocks / reports 的薄数据访问。
import Foundation
import Supabase

enum LiveSupabaseStack {
    struct Services: Sendable {
        let auth: AuthService
        let backend: BackendClient
        let crypto: MessageCrypto
    }

    static func make(
        config: SupabaseConfig?,
        clearLocalCaches: @escaping @Sendable () async -> Void = {}
    ) -> Services {
        let keys = KeychainPrivateKeyStore()
        guard let config else {
            return Services(
                auth: UnimplementedAuthService(),
                backend: UnimplementedBackendClient(),
                crypto: CryptoKitMessageCrypto(keys: keys)
            )
        }
        let client = SupabaseClient(supabaseURL: config.url, supabaseKey: config.anonKey)
        let crypto = CryptoKitMessageCrypto(keys: keys) {
            client.auth.currentUser?.id.uuidString.lowercased() ?? ""
        }
        return Services(
            auth: SupabaseAuthService(client: client, crypto: crypto),
            backend: SupabaseBackendClient(
                client: client,
                crypto: crypto,
                clearLocalCaches: clearLocalCaches
            ),
            crypto: crypto
        )
    }
}

/// `live()` 在翻译模块建好之后把 `clear` 指到当前缓存。删除账号时再调用。
final class LocalCacheHandle: @unchecked Sendable {
    var clear: @Sendable () async -> Void = {}
}

private enum SupabaseIDs {
    static func uuid(_ string: String) -> UUID? {
        UUID(uuidString: string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func orderedPair(_ lhs: UUID, _ rhs: UUID) -> (UUID, UUID) {
        lhs.uuidString.lowercased() < rhs.uuidString.lowercased() ? (lhs, rhs) : (rhs, lhs)
    }

    static func languageCode(_ code: String?) -> String {
        let normalized = LanguageCode.normalize(code ?? "")
        return AppLanguage(code: normalized)?.code ?? AppLanguage.english.code
    }

    static func displayName(_ name: String?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else { return ProfilePlaceholder.displayName }
        return String(trimmed.prefix(80))
    }
}

final class SupabaseAuthService: AuthService {
    private let client: SupabaseClient
    private let crypto: CryptoKitMessageCrypto

    init(client: SupabaseClient, crypto: CryptoKitMessageCrypto) {
        self.client = client
        self.crypto = crypto
    }

    func signInWithApple(
        idToken: String,
        rawNonce: String,
        displayName: String?,
        preferredLanguage: String?
    ) async throws -> UserProfile {
        let session = try await client.auth.signInWithIdToken(
            credentials: OpenIDConnectCredentials(
                provider: .apple,
                idToken: idToken,
                nonce: rawNonce
            )
        )
        let userId = session.user.id
        let bundle = try await crypto.publicKey(for: userId.uuidString)
        return try await upsertProfile(
            userId: userId,
            displayName: displayName,
            preferredLanguage: preferredLanguage,
            publicKey: bundle.publicKey.base64EncodedString()
        )
    }

    func signOut() async throws {
        try await client.auth.signOut()
    }

    func currentUser() async -> UserProfile? {
        guard client.auth.currentSession != nil else { return nil }
        do {
            let userId = try await client.auth.session.user.id
            return try await fetchProfile(id: userId)
        } catch {
            return nil
        }
    }

    func accessToken() async throws -> String? {
        guard client.auth.currentSession != nil else { return nil }
        return try await client.auth.session.accessToken
    }

    private func upsertProfile(
        userId: UUID,
        displayName: String?,
        preferredLanguage: String?,
        publicKey: String
    ) async throws -> UserProfile {
        if var existing = try await fetchProfileRow(id: userId) {
            if existing.publicKey != publicKey {
                let _: PostgrestResponse<Void> = try await client
                    .from("profiles")
                    .update(ProfilePublicKeyUpdate(publicKey: publicKey))
                    .eq("id", value: userId)
                    .execute()
                existing = ProfileRow(
                    id: existing.id,
                    displayName: existing.displayName,
                    preferredLanguage: existing.preferredLanguage,
                    publicKey: publicKey
                )
            }
            let incomingName = SupabaseIDs.displayName(displayName)
            if existing.displayName == ProfilePlaceholder.displayName,
               incomingName != ProfilePlaceholder.displayName {
                let _: PostgrestResponse<Void> = try await client
                    .from("profiles")
                    .update(ProfileNameUpdate(displayName: incomingName))
                    .eq("id", value: userId)
                    .execute()
                return UserProfile(
                    id: userId.uuidString.lowercased(),
                    displayName: incomingName,
                    preferredLanguage: existing.preferredLanguage,
                    publicKey: PublicKeyBundle(
                        userId: userId.uuidString.lowercased(),
                        publicKey: Data(base64Encoded: publicKey) ?? Data()
                    )
                )
            }
            return existing.userProfile()
        }

        let inserted: ProfileRow = try await client
            .from("profiles")
            .insert(ProfileInsert(
                id: userId,
                displayName: SupabaseIDs.displayName(displayName),
                preferredLanguage: SupabaseIDs.languageCode(preferredLanguage),
                publicKey: publicKey
            ))
            .select()
            .single()
            .execute()
            .value
        return inserted.userProfile()
    }

    private func fetchProfile(id: UUID) async throws -> UserProfile? {
        try await fetchProfileRow(id: id)?.userProfile()
    }

    private func fetchProfileRow(id: UUID) async throws -> ProfileRow? {
        let row: ProfileRow? = try await client
            .from("profiles")
            .select()
            .eq("id", value: id)
            .maybeSingle()
            .execute()
            .value
        return row
    }
}

final class SupabaseBackendClient: BackendClient {
    private let client: SupabaseClient
    private let crypto: CryptoKitMessageCrypto
    private let clearLocalCaches: @Sendable () async -> Void

    /// PostgREST 嵌入两个指向 profiles 的外键。约束名和 migration 里的一致。
    private static let conversationColumns = """
    id,user_a,user_b,created_at,\
    profile_a:profiles!conversations_user_a_fkey(id,display_name,preferred_language,public_key),\
    profile_b:profiles!conversations_user_b_fkey(id,display_name,preferred_language,public_key)
    """

    init(
        client: SupabaseClient,
        crypto: CryptoKitMessageCrypto,
        clearLocalCaches: @escaping @Sendable () async -> Void
    ) {
        self.client = client
        self.crypto = crypto
        self.clearLocalCaches = clearLocalCaches
    }

    /// `delete_my_account` 删掉 auth 用户（密文随外键级联）。然后退出登录，清掉本机私钥和本地缓存。
    func deleteAccount() async throws {
        guard client.auth.currentSession != nil else { throw BackendError.notSignedIn }
        let userId = try await client.auth.session.user.id.uuidString
        let _: PostgrestResponse<Void> = try await client.rpc("delete_my_account").execute()
        var signOutError: Error?
        do {
            try await client.auth.signOut()
        } catch {
            signOutError = error
        }
        try? crypto.deletePrivateKey(for: userId)
        await clearLocalCaches()
        if let signOutError { throw signOutError }
    }

    func updatePreferredLanguage(_ code: String) async throws {
        let normalized = LanguageCode.normalize(code)
        guard AppLanguage(code: normalized) != nil else { throw BackendError.invalidIdentifier }
        let me = try await requireUserId()
        let _: PostgrestResponse<Void> = try await client
            .from("profiles")
            .update(ProfileLanguageUpdate(preferredLanguage: normalized))
            .eq("id", value: me)
            .execute()
    }

    func uploadPublicKey(_ key: PublicKeyBundle) async throws {
        guard key.publicKey.count == 32 else { throw BackendError.invalidIdentifier }
        let me = try await requireUserId()
        let _: PostgrestResponse<Void> = try await client
            .from("profiles")
            .update(ProfilePublicKeyUpdate(publicKey: key.publicKey.base64EncodedString()))
            .eq("id", value: me)
            .execute()
    }

    func conversations() async throws -> [Conversation] {
        let me = try await requireUserId()
        let rows: [SupabaseConversationRow] = try await client
            .from("conversations")
            .select(Self.conversationColumns)
            .or("user_a.eq.\(me.uuidString),user_b.eq.\(me.uuidString)")
            .order("created_at", ascending: false)
            .execute()
            .value
        let stamps = try await lastMessageTimes(for: rows.map(\.id))
        return rows.map { makeConversation($0, me: me, lastMessageAt: stamps[$0.id]) }
    }

    func startConversation(withUserId userId: String) async throws -> Conversation {
        let me = try await requireUserId()
        guard let peerId = SupabaseIDs.uuid(userId) else { throw BackendError.invalidIdentifier }
        guard peerId != me else { throw BackendError.invalidIdentifier }
        guard try await fetchProfile(id: peerId) != nil else { throw BackendError.peerNotFound }
        let pair = SupabaseIDs.orderedPair(me, peerId)
        if let existing = try await fetchConversation(userA: pair.0, userB: pair.1, me: me) {
            return existing
        }
        do {
            let inserted: SupabaseConversationRow = try await client
                .from("conversations")
                .insert(ConversationInsert(userA: pair.0, userB: pair.1))
                .select(Self.conversationColumns)
                .single()
                .execute()
                .value
            return makeConversation(inserted, me: me, lastMessageAt: nil)
        } catch {
            if let existing = try await fetchConversation(userA: pair.0, userB: pair.1, me: me) {
                return existing
            }
            throw BackendError.requestFailed(error.localizedDescription)
        }
    }

    func messages(in conversationId: String, before: Date?, limit: Int) async throws -> [EncryptedMessage] {
        guard let conversation = SupabaseIDs.uuid(conversationId) else { throw BackendError.invalidIdentifier }
        _ = try await requireUserId()
        let capped = min(max(limit, 1), 100)
        var query = client
            .from("messages")
            .select()
            .eq("conversation_id", value: conversation)
        if let before {
            query = query.lt("created_at", value: before)
        }
        let rows: [MessageRow] = try await query
            .order("created_at", ascending: false)
            .limit(capped)
            .execute()
            .value
        return try rows.reversed().map { try $0.encryptedMessage() }
    }

    func send(_ payload: EncryptedPayload, to conversationId: String) async throws -> EncryptedMessage {
        guard payload.version == MessageCipher.formatVersion else { throw BackendError.invalidIdentifier }
        guard let conversation = SupabaseIDs.uuid(conversationId) else { throw BackendError.invalidIdentifier }
        let me = try await requireUserId()
        let row: MessageRow = try await client
            .from("messages")
            .insert(MessageInsert(
                conversationId: conversation,
                senderId: me,
                version: payload.version,
                ciphertext: payload.ciphertext.base64EncodedString(),
                nonce: payload.nonce?.base64EncodedString()
            ))
            .select()
            .single()
            .execute()
            .value
        return try row.encryptedMessage()
    }

    func messageStream(conversationId: String) -> AsyncThrowingStream<EncryptedMessage, Error> {
        let client = client
        let conversationKey = conversationId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return AsyncThrowingStream { continuation in
            let channel = client.channel("messages:\(conversationKey)")
            let insertions = channel.postgresChange(
                InsertAction.self,
                schema: "public",
                table: "messages",
                filter: .eq("conversation_id", value: conversationKey)
            )
            let task = Task {
                do {
                    try await channel.subscribeWithError()
                    for await insertion in insertions {
                        try Task.checkCancellation()
                        let row = try insertion.decodeRecord(as: MessageRow.self, decoder: JSONDecoder())
                        continuation.yield(try row.encryptedMessage())
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
                Task { await client.removeChannel(channel) }
            }
        }
    }

    func insertBlock(blockedUserId: String) async throws -> BlockRecord {
        let me = try await requireUserId()
        guard let blocked = SupabaseIDs.uuid(blockedUserId), blocked != me else {
            throw BackendError.invalidIdentifier
        }
        let payload = BlockInsert(blockerId: me, blockedId: blocked)
        do {
            let row: SupabaseBlockRow = try await client
                .from("blocks")
                .insert(payload)
                .select()
                .single()
                .execute()
                .value
            return try row.record()
        } catch {
            let row: SupabaseBlockRow? = try await client
                .from("blocks")
                .select()
                .eq("blocker_id", value: me)
                .eq("blocked_id", value: blocked)
                .maybeSingle()
                .execute()
                .value
            if let row { return try row.record() }
            throw BackendError.requestFailed(error.localizedDescription)
        }
    }

    func deleteBlock(blockedUserId: String) async throws {
        let me = try await requireUserId()
        guard let blocked = SupabaseIDs.uuid(blockedUserId) else { throw BackendError.invalidIdentifier }
        let _: PostgrestResponse<Void> = try await client
            .from("blocks")
            .delete(returning: .minimal)
            .eq("blocker_id", value: me)
            .eq("blocked_id", value: blocked)
            .execute()
    }

    func listBlocks() async throws -> [BlockRecord] {
        let me = try await requireUserId()
        let rows: [SupabaseBlockRow] = try await client
            .from("blocks")
            .select()
            .eq("blocker_id", value: me)
            .order("created_at", ascending: false)
            .execute()
            .value
        return try rows.map { try $0.record() }
    }

    func insertReport(_ draft: BackendReportDraft) async throws -> ReportRecord {
        let me = try await requireUserId()
        guard let reported = SupabaseIDs.uuid(draft.reportedUserId) else {
            throw BackendError.invalidIdentifier
        }
        let reason = draft.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { throw BackendError.invalidIdentifier }
        let messageId = try draft.messageId.map { raw -> UUID in
            guard let id = SupabaseIDs.uuid(raw) else { throw BackendError.invalidIdentifier }
            return id
        }
        let evidence = draft.plaintextEvidence?.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = UUID()
        let createdAt = Date()
        let _: PostgrestResponse<Void> = try await client
            .from("reports")
            .insert(
                ReportInsert(
                    id: id,
                    reporterId: me,
                    reportedId: reported,
                    messageId: messageId,
                    reason: reason,
                    plaintextEvidence: (evidence?.isEmpty == false) ? evidence : nil
                ),
                returning: .minimal
            )
            .execute()
        return ReportRecord(
            id: id.uuidString.lowercased(),
            reporterId: me.uuidString.lowercased(),
            reportedUserId: reported.uuidString.lowercased(),
            messageId: messageId?.uuidString.lowercased(),
            reason: reason,
            plaintextEvidence: (evidence?.isEmpty == false) ? evidence : nil,
            createdAt: createdAt
        )
    }

    func deleteReport(id: String) async throws {
        let me = try await requireUserId()
        guard let reportId = SupabaseIDs.uuid(id) else { throw BackendError.invalidIdentifier }
        // RLS 目前没有 DELETE 策略，这一行对登录用户是空操作。加上 reporter_id，避免以后策略放宽时删到别人的举报。
        let _: PostgrestResponse<Void> = try await client
            .from("reports")
            .delete(returning: .minimal)
            .eq("id", value: reportId)
            .eq("reporter_id", value: me)
            .execute()
    }

    func listReports() async throws -> [ReportRecord] {
        _ = try await requireUserId()
        // 没有 SELECT 策略时 PostgREST 返回空数组，不是错误。
        let rows: [ReportRow] = try await client
            .from("reports")
            .select()
            .order("created_at", ascending: false)
            .execute()
            .value
        return try rows.map { try $0.record() }
    }

    private func requireUserId() async throws -> UUID {
        guard client.auth.currentSession != nil else { throw BackendError.notSignedIn }
        return try await client.auth.session.user.id
    }

    private func fetchProfile(id: UUID) async throws -> UserProfile? {
        let row: ProfileRow? = try await client
            .from("profiles")
            .select()
            .eq("id", value: id)
            .maybeSingle()
            .execute()
            .value
        return row?.userProfile()
    }

    private func fetchConversation(userA: UUID, userB: UUID, me: UUID) async throws -> Conversation? {
        let row: SupabaseConversationRow? = try await client
            .from("conversations")
            .select(Self.conversationColumns)
            .eq("user_a", value: userA)
            .eq("user_b", value: userB)
            .maybeSingle()
            .execute()
            .value
        guard let row else { return nil }
        return makeConversation(row, me: me, lastMessageAt: nil)
    }

    private func lastMessageTimes(for ids: [UUID]) async throws -> [UUID: Date] {
        guard !ids.isEmpty else { return [:] }
        let rows: [LastMessageRow] = try await client
            .from("conversation_last_message")
            .select()
            .in("conversation_id", values: ids.map { $0.uuidString.lowercased() as any PostgrestFilterValue })
            .execute()
            .value
        var times: [UUID: Date] = [:]
        for row in rows {
            if let date = PostgresTimestamp.parse(row.lastMessageAt) {
                times[row.conversationId] = date
            }
        }
        return times
    }

    private func makeConversation(
        _ row: SupabaseConversationRow,
        me: UUID,
        lastMessageAt: Date?
    ) -> Conversation {
        let meId = me.uuidString.lowercased()
        let peerRow = row.profileA.id.uuidString.lowercased() == meId ? row.profileB : row.profileA
        return Conversation(
            id: row.id.uuidString.lowercased(),
            peer: peerRow.userProfile(),
            lastMessageAt: lastMessageAt
        )
    }
}
