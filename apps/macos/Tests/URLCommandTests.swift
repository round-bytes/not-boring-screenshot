import XCTest
@testable import NotBoringScreenshot

/// The URL scheme's commands.
final class URLCommandTests: XCTestCase {
    private func parse(_ text: String) -> URLCommand? {
        URL(string: "notboringscreenshot://" + text).flatMap(URLCommand.init)
    }

    func testEveryCommandIsUnderstood() {
        let names = ["all-in-one", "capture-area", "capture-previous-area", "capture-fullscreen", "capture-window", "self-timer",
                     "scrolling-capture", "pin", "record-screen", "capture-text", "open-annotate", "open-from-clipboard",
                     "toggle-desktop-icons", "hide-desktop-icons", "show-desktop-icons", "open-history", "restore-recently-closed",
                     "open-settings"]
        for name in names { XCTAssertNotNil(parse(name), name) }
        XCTAssertEqual(parse("add-quick-access-overlay?filepath=/tmp/a.png"), .addOverlay(path: "/tmp/a.png"))
    }

    func testPlaceAndAction() {
        XCTAssertEqual(parse("capture-area?x=10&y=20&width=300&height=200&display=2&action=copy"),
                       .captureArea(.init(rect: CGRect(x: 10, y: 20, width: 300, height: 200), display: 2), .copy))
        XCTAssertEqual(parse("capture-fullscreen?action=save"), .captureFullscreen(.init(), .save))
        XCTAssertEqual(parse("capture-text?filepath=/tmp/a%20b.png&linebreaks=false"),
                       .captureText(path: "/tmp/a b.png", .init(), lineBreaks: false))
        XCTAssertEqual(parse("open-settings?tab=quickaccess"), .openSettings(.quickAccess))
    }

    func testWhatIsNotUnderstoodIsNotRun() {
        for text in ["", "delete-everything", "capture-area?x=10", "capture-area?x=a&y=1&width=2&height=2",
                     "capture-area?x=0&y=0&width=0&height=5", "capture-area?action=upload", "capture-fullscreen?display=0",
                     "capture-text?linebreaks=maybe", "pin?filepath=relative.png", "add-quick-access-overlay", "open-settings?tab=nothing"] {
            XCTAssertNil(parse(text), text)
        }
        XCTAssertNil(URLCommand(URL(string: "https://capture-area")!))
    }
}
