import XCTest
@testable import NotBoringScreenshot

/// Which option pills each tool shows.
final class ToolOptionsTests: XCTestCase {
    func testOptionsPerTool() {
        func options(_ tool: Tool, redaction: RedactionStyle = .pixelate) -> [ToolOption] {
            ToolOptions.options(for: tool, selection: nil, redaction: redaction)
        }
        XCTAssertEqual(options(.select), [])
        XCTAssertEqual(options(.rectangle), [.color, .strokeWidth])
        XCTAssertEqual(options(.ellipse), [.color, .strokeWidth, .fill], "the fill toggle the editor had stays")
        XCTAssertEqual(options(.line), [.color, .strokeWidth])
        XCTAssertEqual(options(.filledRectangle), [.color])
        XCTAssertEqual(options(.arrow), [.color, .strokeWidth, .arrowStyle])
        XCTAssertEqual(options(.text), [.color, .fontSize, .textStyle])
        XCTAssertEqual(options(.redaction), [.redactionStyle, .redactionStrength])
        XCTAssertEqual(options(.redaction, redaction: .blur), [.redactionStyle, .redactionStrength])
        XCTAssertEqual(options(.redaction, redaction: .blackOut), [.redactionStyle], "black out has no strength")
        XCTAssertEqual(options(.spotlight), [.spotlightForm, .spotlightStrength])
        XCTAssertEqual(options(.counter), [.color, .strokeWidth, .counterStyle])
        XCTAssertEqual(options(.pencil), [.color, .strokeWidth])
        XCTAssertEqual(options(.highlighter), [.color], "a highlight is a rectangle: a width would change nothing")
        XCTAssertEqual(options(.crop), [], "crop has its own bar")
    }

    func testSelectedAnnotationDecidesOptionsInMoveTool() {
        XCTAssertEqual(ToolOptions.options(for: .select, selection: .arrow, redaction: .pixelate),
                       [.color, .strokeWidth, .arrowStyle])
        XCTAssertEqual(ToolOptions.options(for: .select, selection: .text, redaction: .pixelate),
                       [.color, .fontSize, .textStyle])
        XCTAssertEqual(ToolOptions.options(for: .select, selection: .redaction, redaction: .blackOut), [.redactionStyle])
        XCTAssertEqual(ToolOptions.options(for: .select, selection: .spotlight, redaction: .pixelate),
                       [.spotlightForm, .spotlightStrength])
        XCTAssertEqual(ToolOptions.options(for: .select, selection: nil, redaction: .pixelate), [])
        // Another tool keeps its own options whatever is selected.
        XCTAssertEqual(ToolOptions.options(for: .rectangle, selection: .text, redaction: .pixelate), [.color, .strokeWidth])
    }
}
