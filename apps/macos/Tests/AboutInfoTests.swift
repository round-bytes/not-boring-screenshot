import XCTest
@testable import NotBoringScreenshot

final class AboutInfoTests: XCTestCase {
    func testAcknowledgmentsAreBundledAndNameWhatTheAppShips() throws {
        let text = try XCTUnwrap(AboutInfo.acknowledgments(), "THIRD-PARTY-NOTICES.md is in the app bundle")
        for name in ["Inter", "OFL-1.1", "KeyboardShortcuts", "tiny-skia", "cosmic-text", "uniffi"] {
            XCTAssertTrue(text.contains(name), "notices mention \(name)")
        }
    }

    func testVersionShowsVersionAndBuild() {
        XCTAssertTrue(AboutInfo.version().contains("("), AboutInfo.version())
    }

    func testLinksPointAtTheRepository() {
        XCTAssertEqual(AppEnvironment.issuesURL.absoluteString, "https://github.com/round-bytes/not-boring-screenshot/issues")
    }
}
