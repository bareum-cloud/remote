import AppKit
import XCTest
@testable import TailRemote

final class BareumSourceOfferTests: XCTestCase {
    func testAboutCreditsContainLocalizedSourceLink() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/source"))
        for (korean, label) in [(false, "Source code · AGPL-3.0"), (true, "소스 코드 · AGPL-3.0")] {
            let credits = BareumSourceOffer.credits(url: url, korean: korean)
            XCTAssertEqual(credits.string, label)
            XCTAssertEqual(credits.attribute(.link, at: 0, effectiveRange: nil) as? URL, url)
        }
    }
}
