// Owner: koki — PostgREST 行和 Swift 模型之间的转换。日期按字符串解析，避免依赖 SDK 内部 decoder。
import Foundation

enum ProfilePlaceholder {
    static let displayName = "User"
}

enum PostgresTimestamp {
    static func parse(_ value: String) -> Date? {
        let candidates = [value, value.replacingOccurrences(of: " ", with: "T")]
        for candidate in candidates {
            if let date = fractional.date(from: candidate) ?? whole.date(from: candidate) {
                return date
            }
        }
        return nil
    }

    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let whole: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
}

struct ProfileRow: Decodable {
    let id: UUID
    let displayName: String
    let preferredLanguage: String
    let publicKey: String

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case preferredLanguage = "preferred_language"
        case publicKey = "public_key"
    }

    func userProfile() -> UserProfile {
        let userId = id.uuidString.lowercased()
        let key = Data(base64Encoded: publicKey).map {
            PublicKeyBundle(userId: userId, publicKey: $0)
        }
        return UserProfile(
            id: userId,
            displayName: displayName,
            preferredLanguage: preferredLanguage,
            publicKey: key
        )
    }
}

struct ProfileInsert: Encodable {
    let id: UUID
    let displayName: String
    let preferredLanguage: String
    let publicKey: String

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case preferredLanguage = "preferred_language"
        case publicKey = "public_key"
    }
}

struct ProfilePublicKeyUpdate: Encodable {
    let publicKey: String
    enum CodingKeys: String, CodingKey { case publicKey = "public_key" }
}

struct ProfileLanguageUpdate: Encodable {
    let preferredLanguage: String
    enum CodingKeys: String, CodingKey { case preferredLanguage = "preferred_language" }
}

struct ProfileNameUpdate: Encodable {
    let displayName: String
    enum CodingKeys: String, CodingKey { case displayName = "display_name" }
}

struct SupabaseConversationRow: Decodable {
    let id: UUID
    let userA: UUID
    let userB: UUID
    let createdAt: String
    let profileA: ProfileRow
    let profileB: ProfileRow

    enum CodingKeys: String, CodingKey {
        case id
        case userA = "user_a"
        case userB = "user_b"
        case createdAt = "created_at"
        case profileA = "profile_a"
        case profileB = "profile_b"
    }
}

struct ConversationInsert: Encodable {
    let userA: UUID
    let userB: UUID
    enum CodingKeys: String, CodingKey {
        case userA = "user_a"
        case userB = "user_b"
    }
}

struct LastMessageRow: Decodable {
    let conversationId: UUID
    let lastMessageAt: String

    enum CodingKeys: String, CodingKey {
        case conversationId = "conversation_id"
        case lastMessageAt = "last_message_at"
    }
}

struct MessageRow: Decodable {
    let id: UUID
    let conversationId: UUID
    let senderId: UUID
    let version: Int
    let ciphertext: String
    let nonce: String?
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case conversationId = "conversation_id"
        case senderId = "sender_id"
        case version
        case ciphertext
        case nonce
        case createdAt = "created_at"
    }

    func encryptedMessage() throws -> EncryptedMessage {
        guard let createdAt = PostgresTimestamp.parse(createdAt),
              let cipher = Data(base64Encoded: ciphertext)
        else { throw BackendError.requestFailed("Could not read the encrypted message.") }
        let nonceData = nonce.flatMap { Data(base64Encoded: $0) }
        return EncryptedMessage(
            id: id.uuidString.lowercased(),
            conversationId: conversationId.uuidString.lowercased(),
            senderId: senderId.uuidString.lowercased(),
            payload: EncryptedPayload(version: version, ciphertext: cipher, nonce: nonceData),
            createdAt: createdAt
        )
    }
}

struct MessageInsert: Encodable {
    let conversationId: UUID
    let senderId: UUID
    let version: Int
    let ciphertext: String
    let nonce: String?

    enum CodingKeys: String, CodingKey {
        case conversationId = "conversation_id"
        case senderId = "sender_id"
        case version
        case ciphertext
        case nonce
    }
}

struct SupabaseBlockRow: Decodable {
    let blockerId: UUID
    let blockedId: UUID
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case blockerId = "blocker_id"
        case blockedId = "blocked_id"
        case createdAt = "created_at"
    }

    func record() throws -> BlockRecord {
        guard let createdAt = PostgresTimestamp.parse(createdAt) else {
            throw BackendError.requestFailed("Could not read the block.")
        }
        return BlockRecord(
            blockerId: blockerId.uuidString.lowercased(),
            blockedId: blockedId.uuidString.lowercased(),
            createdAt: createdAt
        )
    }
}

struct BlockInsert: Encodable {
    let blockerId: UUID
    let blockedId: UUID
    enum CodingKeys: String, CodingKey {
        case blockerId = "blocker_id"
        case blockedId = "blocked_id"
    }
}

struct ReportRow: Decodable {
    let id: UUID
    let reporterId: UUID
    let reportedId: UUID
    let messageId: UUID?
    let reason: String
    let plaintextEvidence: String?
    let createdAt: String

    enum CodingKeys: String, CodingKey {
        case id
        case reporterId = "reporter_id"
        case reportedId = "reported_id"
        case messageId = "message_id"
        case reason
        case plaintextEvidence = "plaintext_evidence"
        case createdAt = "created_at"
    }

    func record() throws -> ReportRecord {
        guard let createdAt = PostgresTimestamp.parse(createdAt) else {
            throw BackendError.requestFailed("Could not read the report.")
        }
        return ReportRecord(
            id: id.uuidString.lowercased(),
            reporterId: reporterId.uuidString.lowercased(),
            reportedUserId: reportedId.uuidString.lowercased(),
            messageId: messageId?.uuidString.lowercased(),
            reason: reason,
            plaintextEvidence: plaintextEvidence,
            createdAt: createdAt
        )
    }
}

struct ReportInsert: Encodable {
    let id: UUID
    let reporterId: UUID
    let reportedId: UUID
    let messageId: UUID?
    let reason: String
    let plaintextEvidence: String?

    enum CodingKeys: String, CodingKey {
        case id
        case reporterId = "reporter_id"
        case reportedId = "reported_id"
        case messageId = "message_id"
        case reason
        case plaintextEvidence = "plaintext_evidence"
    }
}
