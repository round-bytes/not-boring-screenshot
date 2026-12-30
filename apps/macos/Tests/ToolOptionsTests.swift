import XCTest
@testable import NotBoringScreenshot

/// Which option pills each tool shows.
final class ToolOptionsTests: XCTestCase {
    func testOptionsPerTool() {
        func options(_ tool: Tool, redaction: RedactionStyle = .pixelate) -> [ToolOption] {
            ToolOptions.options(for: tool, redaction: redaction)
        }
        XCTAssertEqual(options(.select), [])
        XCTAssertEqual(options(.rectangle), [.color, .strokeWidth])
        XCTAssertEqual(options(.ellipse), [.color, .strokeWidth])
        XCTAssertEqual(options(.line), [.color, .strokeWidth])
        XCTAssertEqual(options(.filledRectangle), [.color])
        XCTAssertEqual(options(.arrow), [.color, .strokeWidth, .arrowStyle])
        XCTAssertEqual(options(.text), [.color, .fontSize, .textStyle])
        XCTAssertEqual(options(.redaction), [.redactionStyle, .redactionStrength])
        XCTAssertEqual(options(.redaction, redaction: .blur), [.redactionStyle, .redactionStrength])
        XCTAssertEqual(options(.redaction, redaction: .blackOut), [.redactionStyle], "black out has no strength")
        XCTAssertEqual(options(.spotlight), [.spotlightForm, .spotlightStrength])
        XCTAssertEqual(options(.counter), [.color, .strokeWidth, .counterStyle])
        XCTAssertEqual(options(.pencil), [.color, .strokeWidth, .lock])
        XCTAssertEqual(options(.highlighter), [.color, .strokeWidth, .lock])
        XCTAssertEqual(options(.crop), [], "crop has its own bar")
    }

    func testNothingToWorkOnShowsNoOptions() {
        XCTAssertEqual(ToolOptions.options(for: nil, redaction: .pixelate), [], "the Move tool with nothing selected")
    }
}
