import XCTest
@testable import LingoChat

final class TranslationCoordinatorTests: XCTestCase {
    private func makeCoordinator(
        availability: OnDeviceAvailabilityChecking = MockAvailability(default: .installed),
        detector: LanguageDetecting = FixedDetector(language: "en"),
        onDevice: MockEngine? = MockEngine(.onDevice),
        cloud: MockEngine? = MockEngine(.cloud),
        cache: TranslationCache = InMemoryTranslationCache(),
        policy: TranslationRoutingPolicy = .default,
        router: TranslationRouter? = nil
    ) -> TranslationCoordinator {
        TranslationCoordinator(
            cache: cache,
            router: router ?? TranslationRouter(availability: availability, policy: policy),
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

    func testCloudDisabledReturnsOriginalWithoutCallingCloud() async throws {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = false
        let cloud = MockEngine(.cloud)
        let onDevice = MockEngine(.onDevice)
        let cache = InMemoryTranslationCache()
        let sut = makeCoordinator(
            availability: MockAvailability(default: .unsupported),
            detector: FixedDetector(language: "kk"),
            onDevice: onDevice,
            cloud: cloud,
            cache: cache,
            policy: policy
        )
        let result = try await sut.translate(messageId: "m1", text: "Сәлем", sourceLanguage: nil, targetLanguage: "zh-Hans")
        XCTAssertEqual(result.engine, .unavailable)
        XCTAssertEqual(result.engine.rawValue, "unavailable")
        XCTAssertEqual(result.translatedText, "Сәлем")
        XCTAssertTrue(result.showsUnavailableHint)
        XCTAssertFalse(result.fromCache)
        XCTAssertEqual(cloud.calls, 0)
        XCTAssertEqual(onDevice.calls, 0)
        let count = await cache.count
        XCTAssertEqual(count, 0)
    }

    func testCloudDisabledStillUsesInstalledOnDevicePack() async throws {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = false
        let cloud = MockEngine(.cloud)
        let sut = makeCoordinator(
            availability: MockAvailability(default: .installed),
            cloud: cloud,
            policy: policy
        )
        let result = try await sut.translate(messageId: "m1", text: "Hello", sourceLanguage: "en", targetLanguage: "es")
        XCTAssertEqual(result.engine, .onDevice)
        XCTAssertEqual(cloud.calls, 0)
    }

    func testOnDeviceFailureDoesNotCallCloudWhenDisabled() async {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = false
        let cloud = MockEngine(.cloud)
        let sut = makeCoordinator(
            onDevice: MockEngine(.onDevice, error: DummyError()),
            cloud: cloud,
            policy: policy
        )
        do {
            _ = try await sut.translate(messageId: "m1", text: "Hello", sourceLanguage: "en", targetLanguage: "ru")
            XCTFail("expected on-device error")
        } catch is DummyError {
        } catch {
            XCTFail("unexpected error \(error)")
        }
        XCTAssertEqual(cloud.calls, 0)
    }

    func testRuntimeCloudToggleStopsFurtherCloudCalls() async throws {
        let router = TranslationRouter(availability: MockAvailability(default: .unsupported))
        let cloud = MockEngine(.cloud)
        let sut = makeCoordinator(detector: FixedDetector(language: "en"), cloud: cloud, router: router)
        let first = try await sut.translate(messageId: "m1", text: "Hello", sourceLanguage: "en", targetLanguage: "es")
        XCTAssertEqual(first.engine, .cloud)
        await router.setAllowCloudFallback(false)
        let second = try await sut.translate(messageId: "m2", text: "Hello", sourceLanguage: "en", targetLanguage: "es")
        XCTAssertEqual(second.engine, .unavailable)
        XCTAssertEqual(second.translatedText, "Hello")
        XCTAssertEqual(cloud.calls, 1)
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
