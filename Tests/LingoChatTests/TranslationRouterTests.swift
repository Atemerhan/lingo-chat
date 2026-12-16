import XCTest
@testable import LingoChat

final class TranslationRouterTests: XCTestCase {
    func testSameLanguageIsPassthrough() async {
        let availability = MockAvailability()
        let router = TranslationRouter(availability: availability)
        let route = await router.route(source: "en", target: "en")
        XCTAssertEqual(route, .passthrough)
        XCTAssertEqual(availability.queryCount, 0)
    }

    func testChineseVariantsNormalizeToSameLanguage() async {
        let router = TranslationRouter(availability: MockAvailability())
        let route1 = await router.route(source: "zh", target: "zh-Hans")
        let route2 = await router.route(source: "zh_CN", target: "zh-Hans")
        XCTAssertEqual(route1, .passthrough)
        XCTAssertEqual(route2, .passthrough)
    }

    func testInstalledPairUsesOnDevice() async {
        let availability = MockAvailability(["en>zh-Hans": .installed], default: .unsupported)
        let router = TranslationRouter(availability: availability)
        let route = await router.route(source: "en-US", target: "zh-Hans")
        XCTAssertEqual(route, .onDevice)
    }

    func testKazakhGoesToCloudWithoutQueryingAvailability() async {
        let availability = MockAvailability(default: .installed)
        let router = TranslationRouter(availability: availability)
        let toKazakh = await router.route(source: "ru", target: "kk")
        let fromKazakh = await router.route(source: "kk", target: "zh-Hans")
        XCTAssertEqual(toKazakh, .cloud)
        XCTAssertEqual(fromKazakh, .cloud)
        XCTAssertEqual(availability.queryCount, 0)
    }

    func testUnsupportedPairFallsBackToCloud() async {
        let router = TranslationRouter(availability: MockAvailability(default: .unsupported))
        let route = await router.route(source: "ar", target: "es")
        XCTAssertEqual(route, .cloud)
    }

    func testUnsupportedPairWithoutCloudFallbackIsUnavailable() async {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = false
        let router = TranslationRouter(availability: MockAvailability(default: .unsupported), policy: policy)
        let unsupported = await router.route(source: "ar", target: "es")
        let kazakh = await router.route(source: "kk", target: "en")
        XCTAssertEqual(unsupported, .unavailable)
        XCTAssertEqual(kazakh, .unavailable)
    }

    func testDownloadRequiredUsesCloudByDefault() async {
        let router = TranslationRouter(availability: MockAvailability(default: .supported))
        let route = await router.route(source: "ru", target: "en")
        XCTAssertEqual(route, .cloud)
    }

    func testDownloadRequiredUsesOnDeviceWhenPolicyAllows() async {
        var policy = TranslationRoutingPolicy.default
        policy.useOnDeviceWhenDownloadRequired = true
        let router = TranslationRouter(availability: MockAvailability(default: .supported), policy: policy)
        let route = await router.route(source: "ru", target: "en")
        XCTAssertEqual(route, .onDevice)
    }

    func testUnknownSourceGoesToCloud() async {
        let availability = MockAvailability(default: .installed)
        let router = TranslationRouter(availability: availability)
        let route = await router.route(source: nil, target: "en")
        XCTAssertEqual(route, .cloud)
        XCTAssertEqual(availability.queryCount, 0)
    }

    func testDisablingCloudNeverSelectsCloud() async {
        let router = TranslationRouter(availability: MockAvailability(default: .unsupported))
        await router.setAllowCloudFallback(false)
        let unsupported = await router.route(source: "en", target: "es")
        let kazakh = await router.route(source: "kk", target: "zh-Hans")
        let unknownSource = await router.route(source: nil, target: "en")
        let same = await router.route(source: "en", target: "en-US")
        XCTAssertEqual(unsupported, .unavailable)
        XCTAssertEqual(kazakh, .unavailable)
        XCTAssertEqual(unknownSource, .unavailable)
        XCTAssertEqual(same, .passthrough)
        let allowsCloud = await router.allowsCloudFallback()
        XCTAssertFalse(allowsCloud)
    }

    func testInstalledPairStaysOnDeviceWhenCloudIsOff() async {
        var policy = TranslationRoutingPolicy.default
        policy.allowCloudFallback = false
        let router = TranslationRouter(
            availability: MockAvailability(["en>zh-Hans": .installed], default: .unsupported),
            policy: policy
        )
        let installed = await router.route(source: "en", target: "zh-Hans")
        let missing = await router.route(source: "ru", target: "es")
        XCTAssertEqual(installed, .onDevice)
        XCTAssertEqual(missing, .unavailable)
    }

    func testCloudToggleTakesEffectImmediately() async {
        let router = TranslationRouter(availability: MockAvailability(default: .supported))
        let initialRoute = await router.route(source: "ru", target: "en")
        XCTAssertEqual(initialRoute, .cloud)
        await router.setAllowCloudFallback(false)
        let disabledRoute = await router.route(source: "ru", target: "en")
        XCTAssertEqual(disabledRoute, .unavailable)
        await router.setAllowCloudFallback(true)
        let reenabledRoute = await router.route(source: "ru", target: "en")
        XCTAssertEqual(reenabledRoute, .cloud)
    }

    func testAvailabilityIsCachedPerPair() async {
        let availability = MockAvailability(default: .installed)
        let router = TranslationRouter(availability: availability)
        _ = await router.route(source: "en", target: "es")
        _ = await router.route(source: "en-GB", target: "es")
        _ = await router.route(source: "es", target: "en")
        XCTAssertEqual(availability.queries, ["en>es", "es>en"])

        await router.resetAvailabilityCache()
        _ = await router.route(source: "en", target: "es")
        XCTAssertEqual(availability.queryCount, 3)
    }

    func testMarkOnDeviceFailedSwitchesPairToCloud() async {
        let router = TranslationRouter(availability: MockAvailability(default: .installed))
        let before = await router.route(source: "en", target: "ar")
        await router.markOnDeviceFailed(source: "en", target: "ar")
        let after = await router.route(source: "en", target: "ar")
        XCTAssertEqual(before, .onDevice)
        XCTAssertEqual(after, .cloud)
    }
}
