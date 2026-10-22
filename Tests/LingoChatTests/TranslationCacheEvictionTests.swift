import SwiftData
import XCTest
@testable import LingoChat

final class TranslationCacheEvictionTests: XCTestCase {
    private let maxAge: TimeInterval = 60 * 24 * 60 * 60

    func testDefaultRetentionIsSixtyDaysWithASizeCap() {
        XCTAssertEqual(TranslationCacheLimits.default.maxAge, maxAge)
        XCTAssertGreaterThan(TranslationCacheLimits.default.maxTextBytes, 0)
        XCTAssertEqual(TranslationCacheMaintenance.interval, .seconds(6 * 60 * 60))
        XCTAssertEqual(
            TranslationCacheFileProtection.level,
            .completeUntilFirstUserAuthentication
        )
    }

    func testAgeBoundaryKeepsTheEntryThatIsExactlySixtyDaysOld() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let limits = TranslationCacheLimits(maxAge: maxAge, maxTextBytes: 10_000)
        let keys = TranslationCacheEviction.keysToRemove(
            from: [
                TranslationCacheEvictionCandidate(key: "inside", createdAt: now.addingTimeInterval(-maxAge), byteSize: 4),
                TranslationCacheEvictionCandidate(key: "outside", createdAt: now.addingTimeInterval(-maxAge - 1), byteSize: 4),
            ],
            now: now,
            limits: limits
        )
        XCTAssertEqual(keys, Set(["outside"]))
    }

    func testSizeCapDropsOldestFirstButKeepsTheNewest() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let limits = TranslationCacheLimits(maxAge: maxAge, maxTextBytes: 12)
        let keys = TranslationCacheEviction.keysToRemove(
            from: [
                TranslationCacheEvictionCandidate(key: "oldest", createdAt: now.addingTimeInterval(-30), byteSize: 6),
                TranslationCacheEvictionCandidate(key: "middle", createdAt: now.addingTimeInterval(-20), byteSize: 6),
                TranslationCacheEvictionCandidate(key: "newest", createdAt: now.addingTimeInterval(-10), byteSize: 6),
            ],
            now: now,
            limits: limits
        )
        XCTAssertEqual(keys, Set(["oldest"]))
    }

    func testSingleOversizedEntryIsKept() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let limits = TranslationCacheLimits(maxAge: maxAge, maxTextBytes: 4)
        let keys = TranslationCacheEviction.keysToRemove(
            from: [
                TranslationCacheEvictionCandidate(key: "only", createdAt: now, byteSize: 100),
            ],
            now: now,
            limits: limits
        )
        XCTAssertTrue(keys.isEmpty)
    }

    func testInMemoryStoreEnforcesSizeCap() async {
        let cache = InMemoryTranslationCache(limits: TranslationCacheLimits(maxAge: maxAge, maxTextBytes: 12))
        let now = Date()
        await cache.store(make("oldest", "aaaaaa", now.addingTimeInterval(-30)))
        await cache.store(make("middle", "bbbbbb", now.addingTimeInterval(-20)))
        await cache.store(make("newest", "cccccc", now.addingTimeInterval(-10)))
        let oldest = await cache.entry(messageId: "oldest", targetLanguage: "en")
        let middle = await cache.entry(messageId: "middle", targetLanguage: "en")
        let newest = await cache.entry(messageId: "newest", targetLanguage: "en")
        XCTAssertNil(oldest)
        XCTAssertEqual(middle?.translatedText, "bbbbbb")
        XCTAssertEqual(newest?.translatedText, "cccccc")
    }

    func testSwiftDataStoreEnforcesSizeCap() async throws {
        let container = try SwiftDataTranslationCache.makeContainer(inMemory: true)
        let cache = SwiftDataTranslationCache(modelContainer: container)
        await cache.setLimits(TranslationCacheLimits(maxAge: maxAge, maxTextBytes: 12))
        let now = Date()
        await cache.store(make("oldest", "aaaaaa", now.addingTimeInterval(-30)))
        await cache.store(make("middle", "bbbbbb", now.addingTimeInterval(-20)))
        await cache.store(make("newest", "cccccc", now.addingTimeInterval(-10)))
        let oldest = await cache.entry(messageId: "oldest", targetLanguage: "en")
        let middle = await cache.entry(messageId: "middle", targetLanguage: "en")
        let newest = await cache.entry(messageId: "newest", targetLanguage: "en")
        XCTAssertNil(oldest)
        XCTAssertEqual(middle?.translatedText, "bbbbbb")
        XCTAssertEqual(newest?.translatedText, "cccccc")
    }

    func testFileProtectionIsCompleteUntilFirstUserAuthentication() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("translation-cache-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("TranslationCache.store")
        try Data("cache".utf8).write(to: file)
        let wal = URL(fileURLWithPath: file.path + "-wal")
        try Data("wal".utf8).write(to: wal)

        try TranslationCacheFileProtection.applyRecursively(at: root)

        for url in [root, file, wal] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(
                attributes[.protectionKey] as? FileProtectionType,
                .completeUntilFirstUserAuthentication,
                url.lastPathComponent
            )
        }
    }

    func testOnDiskStoreDirectoryIsProtected() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("translation-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try SwiftDataTranslationCache.makeContainer(directory: folder)
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.path)
        XCTAssertEqual(
            attributes[.protectionKey] as? FileProtectionType,
            .completeUntilFirstUserAuthentication
        )
    }

    func testMaintenanceEvictsOnceOnStart() async {
        let evicted = expectation(description: "evict")
        let task = TranslationCacheMaintenance.start(interval: .seconds(10_000)) {
            evicted.fulfill()
        }
        await fulfillment(of: [evicted], timeout: 2)
        task.cancel()
    }

    private func make(_ id: String, _ text: String, _ createdAt: Date) -> CachedTranslationEntry {
        CachedTranslationEntry(
            messageId: id,
            targetLanguage: "en",
            translatedText: text,
            sourceLanguage: "es",
            engine: .onDevice,
            createdAt: createdAt
        )
    }
}

final class TranslationSettingsTests: XCTestCase {
    func testAllowCloudTranslationKeyAndDefault() throws {
        let name = "TranslationSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(TranslationSettings.allowCloudTranslationKey, "allowCloudTranslation")
        XCTAssertNil(defaults.object(forKey: TranslationSettings.allowCloudTranslationKey))
        XCTAssertTrue(TranslationSettings.allowCloudTranslation(defaults: defaults))

        TranslationSettings.setAllowCloudTranslation(false, defaults: defaults)
        XCTAssertFalse(TranslationSettings.allowCloudTranslation(defaults: defaults))

        TranslationSettings.setAllowCloudTranslation(true, defaults: defaults)
        XCTAssertTrue(TranslationSettings.allowCloudTranslation(defaults: defaults))
    }
}

final class OfflineLanguagePackPlanTests: XCTestCase {
    func testSourcesExcludePreferredLanguageAndKeepStableOrder() {
        XCTAssertEqual(
            OfflineLanguagePacks.sourceCodes(preferred: "en-US"),
            ["zh-Hans", "ru", "kk", "ar", "es"]
        )
        XCTAssertEqual(
            OfflineLanguagePacks.sourceCodes(preferred: "zh-CN"),
            ["en", "ru", "kk", "ar", "es"]
        )
    }
}

final class TranslationUnavailableHintTests: XCTestCase {
    func testIncomingUnavailableResultExposesChatHint() {
        let message = ChatViewModel.DisplayMessage(
            id: "m1",
            senderId: "peer",
            isMine: false,
            original: "Сәлем",
            sourceLanguageHint: "kk",
            translation: TranslationResult(
                translatedText: "Сәлем",
                detectedSourceLanguage: "kk",
                engine: .unavailable,
                fromCache: false
            ),
            createdAt: Date()
        )
        XCTAssertEqual(message.displayText, "Сәлем")
        XCTAssertFalse(message.isTranslated)
        XCTAssertTrue(message.showsTranslationUnavailableHint)
        XCTAssertTrue(message.translation?.showsUnavailableHint == true)
    }

    func testOwnMessagesDoNotShowTheHint() {
        let message = ChatViewModel.DisplayMessage(
            id: "m1",
            senderId: "me",
            isMine: true,
            original: "Hello",
            sourceLanguageHint: nil,
            translation: TranslationResult(
                translatedText: "Hello",
                detectedSourceLanguage: "en",
                engine: .unavailable,
                fromCache: false
            ),
            createdAt: Date()
        )
        XCTAssertFalse(message.showsTranslationUnavailableHint)
        XCTAssertFalse(message.isTranslated)
    }
}
