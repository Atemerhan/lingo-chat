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

    /// 淘汰时用的体积：只计译文 UTF-8 字节，不含 SQLite 页开销。
    var approximateTextBytes: Int { translatedText.utf8.count }
}

/// 本地译文缓存的保留策略。
struct TranslationCacheLimits: Equatable, Sendable {
    /// 超过这个年龄的条目会被删掉。默认 60 天。
    var maxAge: TimeInterval
    /// 幸存条目的译文字节总和上限。超出时从最旧的开始删，但至少保留最新的一条，
    /// 避免一条超长译文永远写不进缓存、每次都重新翻译。
    var maxTextBytes: Int

    static let `default` = TranslationCacheLimits(
        maxAge: 60 * 24 * 60 * 60,
        maxTextBytes: 8 * 1024 * 1024
    )
}

struct TranslationCacheEvictionCandidate: Equatable, Sendable {
    var key: String
    var createdAt: Date
    var byteSize: Int
}

enum TranslationCacheEviction {
    /// 先丢掉 `createdAt` 早于 `now - maxAge` 的条目（刚好等于窗口边界的留下），
    /// 再按时间从旧到新丢弃，直到译文字节数不超过上限。
    static func keysToRemove(
        from candidates: [TranslationCacheEvictionCandidate],
        now: Date,
        limits: TranslationCacheLimits
    ) -> Set<String> {
        let cutoff = now.addingTimeInterval(-limits.maxAge)
        var remove = Set(candidates.filter { $0.createdAt < cutoff }.map(\.key))
        var kept = candidates.filter { !remove.contains($0.key) }
        kept.sort { lhs, rhs in
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.key < rhs.key
        }
        var total = kept.reduce(0) { $0 + max(0, $1.byteSize) }
        var index = 0
        while total > limits.maxTextBytes && index < kept.count - 1 {
            let candidate = kept[index]
            remove.insert(candidate.key)
            total -= max(0, candidate.byteSize)
            index += 1
        }
        return remove
    }
}

/// 进程内定期调用 `TranslationCache.evictExpired`。启动时先清一次，之后按 `interval` 重复。
enum TranslationCacheMaintenance {
    static let interval: Duration = .seconds(6 * 60 * 60)

    static func start(
        interval: Duration = interval,
        evict: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        Task.detached {
            await evict()
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                if Task.isCancelled { break }
                await evict()
            }
        }
    }
}

/// 译文是解密后的明文。store 文件使用
/// `completeUntilFirstUserAuthentication`：首次解锁后即可读（锁屏后后台仍可用），
/// 比 `complete` 更适合聊天，同时避免开机后、首次解锁前被读到。
enum TranslationCacheFileProtection {
    static let level = FileProtectionType.completeUntilFirstUserAuthentication

    static func applyRecursively(at url: URL, fileManager: FileManager = .default) throws {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        try fileManager.setAttributes([.protectionKey: level], ofItemAtPath: url.path)
        guard isDirectory.boolValue else { return }
        let children = try fileManager.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for child in children {
            try applyRecursively(at: child, fileManager: fileManager)
        }
    }
}

protocol TranslationCache: Sendable {
    func entry(messageId: String, targetLanguage: String) async -> CachedTranslationEntry?
    func store(_ entry: CachedTranslationEntry) async
    /// 消息被删除/举报隐藏时清掉它的所有译文。
    func removeAll(forMessageId messageId: String) async
    /// 设置页"清除翻译缓存"、退出登录时调用。
    func removeAll() async
    /// 丢掉超过保留期或体积上限的条目。写入时会调用，App 也会定期调用。
    func evictExpired(now: Date) async
}

enum TranslationCacheKey {
    static func make(messageId: String, targetLanguage: String) -> String {
        "\(messageId)|\(LanguageCode.normalize(targetLanguage))"
    }
}

// MARK: - 内存实现（测试、预览、SwiftData 初始化失败时兜底）

actor InMemoryTranslationCache: TranslationCache {
    private var storage: [String: CachedTranslationEntry] = [:]
    private var limits: TranslationCacheLimits

    init(limits: TranslationCacheLimits = .default) {
        self.limits = limits
    }

    func setLimits(_ limits: TranslationCacheLimits) {
        self.limits = limits
    }

    func entry(messageId: String, targetLanguage: String) -> CachedTranslationEntry? {
        storage[TranslationCacheKey.make(messageId: messageId, targetLanguage: targetLanguage)]
    }

    func store(_ entry: CachedTranslationEntry) {
        storage[TranslationCacheKey.make(messageId: entry.messageId, targetLanguage: entry.targetLanguage)] = entry
        evictExpired(now: Date())
    }

    func removeAll(forMessageId messageId: String) {
        storage = storage.filter { $0.value.messageId != messageId }
    }

    func removeAll() {
        storage.removeAll()
    }

    func evictExpired(now: Date) {
        let candidates = storage.map { key, entry in
            TranslationCacheEvictionCandidate(
                key: key,
                createdAt: entry.createdAt,
                byteSize: entry.approximateTextBytes
            )
        }
        for key in TranslationCacheEviction.keysToRemove(from: candidates, now: now, limits: limits) {
            storage.removeValue(forKey: key)
        }
    }

    var count: Int { storage.count }
}

// MARK: - SwiftData 持久化实现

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
    private var limits: TranslationCacheLimits = .default

    func setLimits(_ limits: TranslationCacheLimits) {
        self.limits = limits
    }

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
        evictExpired(now: Date())
        protectStoreFiles()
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

    func evictExpired(now: Date) {
        guard let records = try? modelContext.fetch(FetchDescriptor<CachedTranslationRecord>()) else { return }
        let candidates = records.map { record in
            TranslationCacheEvictionCandidate(
                key: record.key,
                createdAt: record.createdAt,
                byteSize: record.translatedText.utf8.count
            )
        }
        let doomed = TranslationCacheEviction.keysToRemove(from: candidates, now: now, limits: limits)
        guard !doomed.isEmpty else { return }
        for record in records where doomed.contains(record.key) {
            modelContext.delete(record)
        }
        try? modelContext.save()
        protectStoreFiles()
    }

    private func deleteAll(matching descriptor: FetchDescriptor<CachedTranslationRecord>) {
        guard let records = try? modelContext.fetch(descriptor) else { return }
        records.forEach { modelContext.delete($0) }
        try? modelContext.save()
        protectStoreFiles()
    }

    private func record(forKey key: String) -> CachedTranslationRecord? {
        var descriptor = FetchDescriptor<CachedTranslationRecord>(
            predicate: #Predicate<CachedTranslationRecord> { $0.key == key }
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }

    private func protectStoreFiles() {
        for configuration in modelContainer.configurations where !configuration.isStoredInMemoryOnly {
            try? TranslationCacheFileProtection.applyRecursively(at: configuration.url.deletingLastPathComponent())
        }
    }
}

extension SwiftDataTranslationCache {
    /// 独立的 store 目录，和其他 SwiftData 数据分开，方便整体清除和单独加文件保护。
    static func makeContainer(inMemory: Bool = false, directory: URL? = nil) throws -> ModelContainer {
        let schema = Schema([CachedTranslationRecord.self])
        if inMemory {
            let configuration = ModelConfiguration(
                "TranslationCache",
                schema: schema,
                isStoredInMemoryOnly: true
            )
            return try ModelContainer(for: schema, configurations: [configuration])
        }

        let folder = try directory ?? defaultStoreDirectory()
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: TranslationCacheFileProtection.level]
        )
        let storeURL = folder.appendingPathComponent("TranslationCache.store")
        let configuration = ModelConfiguration(
            "TranslationCache",
            schema: schema,
            url: storeURL,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        try? TranslationCacheFileProtection.applyRecursively(at: folder)
        return container
    }

    static func defaultStoreDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appendingPathComponent("LingoChatTranslationCache", isDirectory: true)
    }
}
