import XCTest
@testable import LingoChat

final class LegalConsentStoreTests: XCTestCase {
    private var suiteName = ""

    override func setUp() {
        super.setUp()
        suiteName = "legal-consent-\(UUID().uuidString)"
    }

    override func tearDown() {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testAcceptanceIsRequiredUntilTheCurrentVersionIsStored() async {
        let suiteName = suiteName
        await MainActor.run {
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let store = LegalConsentStore(defaults: defaults, currentVersion: "2026-10")
            XCTAssertFalse(store.hasAcceptedCurrent)
            store.accept()
            XCTAssertTrue(store.hasAcceptedCurrent)

            let reloaded = LegalConsentStore(defaults: defaults, currentVersion: "2026-10")
            XCTAssertTrue(reloaded.hasAcceptedCurrent)

            let bumped = LegalConsentStore(defaults: defaults, currentVersion: "2026-11")
            XCTAssertFalse(bumped.hasAcceptedCurrent)
        }
    }

    func testResetClearsAcceptance() async {
        let suiteName = suiteName
        await MainActor.run {
            let defaults = UserDefaults(suiteName: suiteName)!
            let store = LegalConsentStore(defaults: defaults, currentVersion: LegalDocuments.version)
            store.accept()
            store.reset()
            XCTAssertFalse(store.hasAcceptedCurrent)
            XCTAssertNil(defaults.string(forKey: LegalDocuments.storageKey))
        }
    }
}

final class CloudTranslationPreferenceTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "cloud-pref-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testCloudTranslationStaysOnUntilTheUserTurnsItOff() {
        XCTAssertTrue(CloudTranslationPreference.isAllowed(defaults: defaults))
        CloudTranslationPreference.setAllowed(false, defaults: defaults)
        XCTAssertFalse(CloudTranslationPreference.isAllowed(defaults: defaults))
        CloudTranslationPreference.setAllowed(true, defaults: defaults)
        XCTAssertTrue(CloudTranslationPreference.isAllowed(defaults: defaults))
    }
}
