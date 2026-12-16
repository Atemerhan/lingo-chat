import SwiftData
import XCTest
@testable import LingoChat

/// 同一组用例分别跑内存实现（本类）和 SwiftData 实现（子类）。
class InMemoryTranslationCacheTests: XCTestCase {
    func makeCache() throws -> TranslationCache { InMemoryTranslationCache() }

    private func entry(_ id: String, _ target: String, _ text: String, engine: TranslationEngine = .cloud) -> CachedTranslationEntry {
        CachedTranslationEntry(messageId: id, targetLanguage: target, translatedText: text, sourceLanguage: "kk", engine: engine)
    }

    func testMissReturnsNil() async throws {
        let cache = try makeCache()
        let value = await cache.entry(messageId: "m1", targetLanguage: "en")
        XCTAssertNil(value)
    }

    func testStoreThenRead() async throws {
        let cache = try makeCache()
        await cache.store(entry("m1", "zh-Hans", "你好", engine: .onDevice))
        let value = await cache.entry(messageId: "m1", targetLanguage: "zh-Hans")
        XCTAssertEqual(value?.translatedText, "你好")
        XCTAssertEqual(value?.engine, .onDevice)
        XCTAssertEqual(value?.sourceLanguage, "kk")
    }

    func testKeyedByMessageAndTargetLanguage() async throws {
        let cache = try makeCache()
        await cache.store(entry("m1", "en", "Hello"))
        await cache.store(entry("m1", "es", "Hola"))
        await cache.store(entry("m2", "en", "Bye"))
        let m1en = await cache.entry(messageId: "m1", targetLanguage: "en")
        let m1es = await cache.entry(messageId: "m1", targetLanguage: "es")
        let m2en = await cache.entry(messageId: "m2", targetLanguage: "en")
        let m2es = await cache.entry(messageId: "m2", targetLanguage: "es")
        XCTAssertEqual(m1en?.translatedText, "Hello")
        XCTAssertEqual(m1es?.translatedText, "Hola")
        XCTAssertEqual(m2en?.translatedText, "Bye")
        XCTAssertNil(m2es)
    }

    func testTargetLanguageIsNormalized() async throws {
        let cache = try makeCache()
        await cache.store(entry("m1", "zh", "你好"))
        let value = await cache.entry(messageId: "m1", targetLanguage: "zh-Hans-CN")
        XCTAssertEqual(value?.translatedText, "你好")
    }

    func testStoreOverwrites() async throws {
        let cache = try makeCache()
        await cache.store(entry("m1", "en", "Old"))
        await cache.store(entry("m1", "en", "New", engine: .onDevice))
        let value = await cache.entry(messageId: "m1", targetLanguage: "en")
        XCTAssertEqual(value?.translatedText, "New")
        XCTAssertEqual(value?.engine, .onDevice)
    }

    func testRemoveAllForMessage() async throws {
        let cache = try makeCache()
        await cache.store(entry("m1", "en", "A"))
        await cache.store(entry("m1", "es", "B"))
        await cache.store(entry("m2", "en", "C"))
        await cache.removeAll(forMessageId: "m1")
        let m1en = await cache.entry(messageId: "m1", targetLanguage: "en")
        let m1es = await cache.entry(messageId: "m1", targetLanguage: "es")
        let m2en = await cache.entry(messageId: "m2", targetLanguage: "en")
        XCTAssertNil(m1en)
        XCTAssertNil(m1es)
        XCTAssertEqual(m2en?.translatedText, "C")
    }

    func testDropsEntriesOlderThanSixtyDaysOnStore() async throws {
        let cache = try makeCache()
        let oldDate = Date().addingTimeInterval(-(61 * 24 * 60 * 60))
        await cache.store(CachedTranslationEntry(
            messageId: "old", targetLanguage: "en", translatedText: "old",
            sourceLanguage: "es", engine: .onDevice, createdAt: oldDate
        ))
        await cache.store(CachedTranslationEntry(
            messageId: "new", targetLanguage: "en", translatedText: "new",
            sourceLanguage: "es", engine: .cloud, createdAt: Date()
        ))
        let old = await cache.entry(messageId: "old", targetLanguage: "en")
        let fresh = await cache.entry(messageId: "new", targetLanguage: "en")
        XCTAssertNil(old)
        XCTAssertEqual(fresh?.translatedText, "new")
    }

    func testKeepsEntriesYoungerThanSixtyDays() async throws {
        let cache = try makeCache()
        let created = Date().addingTimeInterval(-(59 * 24 * 60 * 60))
        await cache.store(CachedTranslationEntry(
            messageId: "m1", targetLanguage: "en", translatedText: "kept",
            sourceLanguage: "es", engine: .onDevice, createdAt: created
        ))
        let value = await cache.entry(messageId: "m1", targetLanguage: "en")
        XCTAssertEqual(value?.translatedText, "kept")
    }

    func testRemoveAll() async throws {
        let cache = try makeCache()
        await cache.store(entry("m1", "en", "A"))
        await cache.store(entry("m2", "en", "B"))
        await cache.removeAll()
        let m1 = await cache.entry(messageId: "m1", targetLanguage: "en")
        let m2 = await cache.entry(messageId: "m2", targetLanguage: "en")
        XCTAssertNil(m1)
        XCTAssertNil(m2)
    }
}

final class SwiftDataTranslationCacheTests: InMemoryTranslationCacheTests {
    private var container: ModelContainer?

    override func makeCache() throws -> TranslationCache {
        let container = try SwiftDataTranslationCache.makeContainer(inMemory: true)
        self.container = container
        return SwiftDataTranslationCache(modelContainer: container)
    }

    func testPersistsAcrossActorInstancesOnSameContainer() async throws {
        let container = try SwiftDataTranslationCache.makeContainer(inMemory: true)
        let first = SwiftDataTranslationCache(modelContainer: container)
        await first.store(CachedTranslationEntry(
            messageId: "m1", targetLanguage: "ar", translatedText: "مرحبا", sourceLanguage: "en", engine: .onDevice
        ))
        let second = SwiftDataTranslationCache(modelContainer: container)
        let value = await second.entry(messageId: "m1", targetLanguage: "ar")
        XCTAssertEqual(value?.translatedText, "مرحبا")
    }
}
