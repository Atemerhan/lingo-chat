import XCTest
@testable import LingoChat

final class ObjectionableContentFilterTests: XCTestCase {
    private let filter = KeywordObjectionableContentFilter()

    func testCleanTextIsAllowed() {
        XCTAssertEqual(filter.evaluate("See you tomorrow", direction: .outgoing), .allow)
        XCTAssertEqual(filter.evaluate("   ", direction: .incoming), .allow)
    }

    func testOutgoingMatchBlocksAndIncomingMatchFlags() {
        let outgoing = filter.evaluate("this is porn", direction: .outgoing)
        XCTAssertEqual(outgoing.action, .block)
        XCTAssertEqual(outgoing.matches.map(\.category), [.sexualContent])

        let incoming = filter.evaluate("this is porn", direction: .incoming)
        XCTAssertEqual(incoming.action, .flag)
        XCTAssertEqual(incoming.matches.map(\.text), ["porn"])
    }

    func testMatchIsCaseInsensitiveAndIgnoresExtraSpaces() {
        XCTAssertEqual(filter.evaluate("PoRn", direction: .outgoing).action, .block)
        XCTAssertEqual(filter.evaluate("please  KILL   yourself", direction: .incoming).action, .flag)
    }

    func testAsciiWordsDoNotMatchInsideOtherWords() {
        XCTAssertEqual(filter.evaluate("a portrait of the harbor", direction: .outgoing), .allow)
        XCTAssertEqual(filter.evaluate("pornography is not allowed", direction: .outgoing).action, .block)
    }

    func testNonAsciiTermsUseSubstringMatch() {
        let verdict = filter.evaluate("不要发色情链接", direction: .outgoing)
        XCTAssertEqual(verdict.action, .block)
        XCTAssertEqual(verdict.matches.map(\.text), ["色情"])
    }

    func testExtraTermsExtendTheList() {
        let custom = KeywordObjectionableContentFilter(
            terms: [],
            extraTerms: [ObjectionableTerm("badphrase", .other)]
        )
        XCTAssertEqual(custom.evaluate("hello", direction: .outgoing), .allow)
        let verdict = custom.evaluate("a badphrase here", direction: .outgoing)
        XCTAssertEqual(verdict.action, .block)
        XCTAssertEqual(verdict.matches, [ObjectionableTerm("badphrase", .other)])
    }

    func testPolicyCanChangeTheIncomingAction() {
        var policy = ContentFilterPolicy()
        policy.incoming = .block
        let custom = KeywordObjectionableContentFilter(
            terms: [ObjectionableTerm("forbidden", .harassment)],
            policy: policy
        )
        XCTAssertEqual(custom.evaluate("forbidden", direction: .incoming).action, .block)
        XCTAssertEqual(custom.evaluate("forbidden", direction: .outgoing).action, .block)
    }
}
