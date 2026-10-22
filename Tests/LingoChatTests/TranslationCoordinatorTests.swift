import XCTest
@testable import LingoChat

final class TranslationCoordinatorTests: XCTestCase {
    private func makeCoordinator(
        availability: OnDeviceAvailabilityChecking? = MockAvailability(default: .installed),
        detector: LanguageDetecting = FixedDetector(language: "en"),
        onDevice: MockEngine? = MockEngine(.onDevice),
        cloud: MockEngine? = MockEngine(.cloud),
        cache: TranslationCache = InMemoryTranslationCache()
    ) -> TranslationCoordinator {
        TranslationCoordinator(
            cache: cache,
            router: TranslationRouter(availability: availability),
            detector: detector,
            onDevice: onDevice,
            cloud: cloud
        )
    }

    func testOnDeviceTranslationIsCached() async throws {
        let onDevice = MockEngine(.onDevice)
        let sut = makeCoordinator(onDevice: onDevice)

        let first = try await sut.translate(messageId: "m1", text: "Hello", sourceLanguage: nil, targetLanguage: "es")
        XCTAssertEqual(first.engine, .onDevice)
        XCTAssertFalse(first.fromCache)
        XCTAssertEqual(first.detectedSourceLanguage, "en")

        let second = try await sut.translate(messageId: "m1", text: "Hello", sourceLanguage: nil, targetLanguage: "es")
        XCTAssertTrue(second.fromCache)
        XCTAssertEqual(second.translatedText, first.translatedText)
        XCTAssertEqual(second.engine, .onDevice)
        XCTAssertEqual(onDevice.calls, 1)
    }

    func testKazakhUsesCloud() async throws {
        let cloud = MockEngine(.cloud)
        let onDevice = MockEngine(.onDevice)
        let sut = makeCoordinator(detector: FixedDetector(language: "kk"), onDevice: onDevice, cloud: cloud)
        let result = try await sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "zh-Hans")
        XCTAssertEqual(result.engine, .cloud)
        XCTAssertEqual(cloud.calls, 1)
        XCTAssertEqual(onDevice.calls, 0)
    }

    func testOnDeviceFailureFallsBackToCloud() async throws {
        let cloud = MockEngine(.cloud)
        let sut = makeCoordinator(onDevice: MockEngine(.onDevice, error: DummyError()), cloud: cloud)
        let result = try await sut.translate(messageId: "m1", text: "Hello", sourceLanguage: "en", targetLanguage: "ru")
        XCTAssertEqual(result.engine, .cloud)
        XCTAssertEqual(cloud.calls, 1)
    }

    func testSameLanguageIsPassthroughAndNotCached() async throws {
        let cache = InMemoryTranslationCache()
        let sut = makeCoordinator(cache: cache)
        let result = try await sut.translate(messageId: "m1", text: "Hi", sourceLanguage: "en", targetLanguage: "en")
        XCTAssertEqual(result.engine, .passthrough)
        XCTAssertEqual(result.translatedText, "Hi")
        let count = await cache.count
        XCTAssertEqual(count, 0)
    }

    func testCloudNotConfiguredThrows() async {
        let sut = makeCoordinator(detector: FixedDetector(language: "kk"), cloud: nil)
        do {
            _ = try await sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "en")
            XCTFail("expected error")
        } catch {
            XCTAssertEqual(error as? TranslationError, .cloudNotConfigured)
        }
    }

    func testFailureIsNotCached() async throws {
        let cloud = MockEngine(.cloud, error: DummyError())
        let cache = InMemoryTranslationCache()
        let sut = makeCoordinator(detector: FixedDetector(language: "kk"), cloud: cloud, cache: cache)
        _ = try? await sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "en")
        let count = await cache.count
        XCTAssertEqual(count, 0)

        cloud.error = nil
        let result = try await sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "en")
        XCTAssertEqual(result.engine, .cloud)
        XCTAssertFalse(result.fromCache)
    }

    func testConcurrentRequestsForSameMessageAreDeduplicated() async throws {
        let cloud = MockEngine(.cloud)
        cloud.delayNanoseconds = 100_000_000
        let sut = makeCoordinator(detector: FixedDetector(language: "kk"), cloud: cloud)

        async let a = sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "en")
        async let b = sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "en")
        let results = try await [a, b]
        XCTAssertEqual(results[0].translatedText, results[1].translatedText)
        XCTAssertEqual(cloud.calls, 1)
    }
}

final class LanguageCodeTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(LanguageCode.normalize("zh"), "zh-Hans")
        XCTAssertEqual(LanguageCode.normalize("zh_Hans_CN"), "zh-Hans")
        XCTAssertEqual(LanguageCode.normalize("zh-TW"), "zh-Hant")
        XCTAssertEqual(LanguageCode.normalize("en-Latn-US"), "en")
        XCTAssertEqual(LanguageCode.normalize("KK"), "kk")
        XCTAssertEqual(LanguageCode.normalize("ar-SA"), "ar")
    }

    func testRightToLeft() {
        XCTAssertTrue(LanguageCode.isRightToLeft("ar"))
        XCTAssertTrue(AppLanguage.arabic.isRightToLeft)
        XCTAssertFalse(AppLanguage.kazakh.isRightToLeft)
        XCTAssertFalse(LanguageCode.isRightToLeft("zh-Hans"))
    }

    func testDefaultLanguagePicksFirstSupported() {
        XCTAssertEqual(AppEnvironment.defaultLanguage(preferred: ["fr-FR", "kk-KZ", "en"]), "kk")
        XCTAssertEqual(AppEnvironment.defaultLanguage(preferred: ["fr-FR"]), "en")
        XCTAssertEqual(AppEnvironment.defaultLanguage(preferred: ["zh-Hans-CN"]), "zh-Hans")
    }
}
