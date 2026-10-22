// Owner: zhasi
import Foundation
import SwiftData

/// 一条缓存的译文。键 = 消息 id + 归一化后的目标语言。
struct CachedTranslationEntry: Equatable, Sendable {
    let messageId: String
    let targetLanguage: String
    let translatedText: String
    let sourceLanguage: String?
    let engine: TranslationEngine
    let createdAt: Date

    init(
        messageId: String,
        targetLanguage: String,
        translatedText: String,
        sourceLanguage: String?,
        engine: TranslationEngine,
        createdAt: Date = Date()
    ) {
        self.messageId = messageId
        self.targetLanguage = LanguageCode.normalize(targetLanguage)
        self.translatedText = translatedText
        self.sourceLanguage = sourceLanguage
        self.engine = engine
        self.createdAt = createdAt
    }
}

protocol TranslationCache: Sendable {
    func entry(messageId: String, targetLanguage: String) async -> CachedTranslationEntry?
    func store(_ entry: CachedTranslationEntry) async
    /// 消息被删除/举报隐藏时清掉它的所有译文。
    func removeAll(forMessageId messageId: String) async
    /// 设置页"清除翻译缓存"、退出登录时调用。
    func removeAll() async
}

enum TranslationCacheKey {
    static func make(messageId: String, targetLanguage: String) -> String {
        "\(messageId)|\(LanguageCode.normalize(targetLanguage))"
    }
}

// MARK: - 内存实现（测试、预览、SwiftData 初始化失败时兜底）

actor InMemoryTranslationCache: TranslationCache {
    private var storage: [String: CachedTranslationEntry] = [:]

    init() {}

    func entry(messageId: String, targetLanguage: String) -> CachedTranslationEntry? {
        storage[TranslationCacheKey.make(messageId: messageId, targetLanguage: targetLanguage)]
    }

    func store(_ entry: CachedTranslationEntry) {
        storage[TranslationCacheKey.make(messageId: entry.messageId, targetLanguage: entry.targetLanguage)] = entry
    }

    func removeAll(forMessageId messageId: String) {
        storage = storage.filter { $0.value.messageId != messageId }
    }

    func removeAll() {
        storage.removeAll()
    }

    var count: Int { storage.count }
}

// MARK: - SwiftData 持久化实现

/// 译文是解密后的明文，只存在本机。
/// TODO(zhasi): 给 store 文件加 `FileProtectionType.complete`，并加按时间/条数淘汰。
@Model
final class CachedTranslationRecord {
    @Attribute(.unique) var key: String
    var messageId: String
    var targetLanguage: String
    var translatedText: String
    var sourceLanguage: String?
    var engineRaw: String
    var createdAt: Date

    init(entry: CachedTranslationEntry) {
        self.key = TranslationCacheKey.make(messageId: entry.messageId, targetLanguage: entry.targetLanguage)
        self.messageId = entry.messageId
        self.targetLanguage = entry.targetLanguage
        self.translatedText = entry.translatedText
        self.sourceLanguage = entry.sourceLanguage
        self.engineRaw = entry.engine.rawValue
        self.createdAt = entry.createdAt
    }

    func update(from entry: CachedTranslationEntry) {
        translatedText = entry.translatedText
        sourceLanguage = entry.sourceLanguage
        engineRaw = entry.engine.rawValue
        createdAt = entry.createdAt
    }

    var entry: CachedTranslationEntry {
        CachedTranslationEntry(
            messageId: messageId,
            targetLanguage: targetLanguage,
            translatedText: translatedText,
            sourceLanguage: sourceLanguage,
            engine: TranslationEngine(rawValue: engineRaw) ?? .cloud,
            createdAt: createdAt
        )
    }
}

@ModelActor
actor SwiftDataTranslationCache: TranslationCache {
    func entry(messageId: String, targetLanguage: String) -> CachedTranslationEntry? {
        record(forKey: TranslationCacheKey.make(messageId: messageId, targetLanguage: targetLanguage))?.entry
    }

    func store(_ entry: CachedTranslationEntry) {
        let key = TranslationCacheKey.make(messageId: entry.messageId, targetLanguage: entry.targetLanguage)
        if let existing = record(forKey: key) {
            existing.update(from: entry)
        } else {
            modelContext.insert(CachedTranslationRecord(entry: entry))
        }
        try? modelContext.save()
    }

    // 逐条删除而不是 batch delete：batch delete 不会同步到已注册在 context 里的对象。
    func removeAll(forMessageId messageId: String) {
        let descriptor = FetchDescriptor<CachedTranslationRecord>(
            predicate: #Predicate<CachedTranslationRecord> { $0.messageId == messageId }
        )
        deleteAll(matching: descriptor)
    }

    func removeAll() {
        deleteAll(matching: FetchDescriptor<CachedTranslationRecord>())
    }

    private func deleteAll(matching descriptor: FetchDescriptor<CachedTranslationRecord>) {
        guard let records = try? modelContext.fetch(descriptor) else { return }
        records.forEach { modelContext.delete($0) }
        try? modelContext.save()
    }

    private func record(forKey key: String) -> CachedTranslationRecord? {
        var descriptor = FetchDescriptor<CachedTranslationRecord>(
            predicate: #Predicate<CachedTranslationRecord> { $0.key == key }
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}

extension SwiftDataTranslationCache {
    /// 独立的 store 文件，和其他 SwiftData 数据分开，方便整体清除。
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([CachedTranslationRecord.self])
        let configuration = ModelConfiguration(
            "TranslationCache",
            schema: schema,
            isStoredInMemoryOnly: inMemory
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
