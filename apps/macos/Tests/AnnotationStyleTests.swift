import XCTest
@testable import NotBoringScreenshot

/// The arrow and text styles the editor offers.
@MainActor
final class AnnotationStyleTests: XCTestCase {
    func testTheFourArrowAndSevenTextStylesAreOffered() {
        XCTAssertEqual(EditorTopBar.arrowStyles.map(\.style), [.tapered, .fancy, .curved, .double])
        XCTAssertEqual(EditorTopBar.textStyles.map(\.style),
                       [.plain, .rounded, .outlined, .monospaced, .boxed, .monospacedBoxed, .roundedBoxed])
    }

    func testTypingUsesTheFontTheStyleIsDrawnIn() {
        let mono = TextEditingController.font(for: .monospacedBoxed, size: 20)
        XCTAssertTrue(mono.isFixedPitch)
        let rounded = TextEditingController.font(for: .rounded, size: 20)
        XCTAssertNotEqual(rounded.fontName, NSFont.systemFont(ofSize: 20, weight: .semibold).fontName)
        XCTAssertEqual(TextEditingController.font(for: .outlined, size: 20).familyName, "Inter")
    }

    func testEveryArrowStyleIsRemembered() throws {
        for (name, style) in [("curved", ArrowStyle.curved), ("fancy", .fancy), ("double", .double), ("straight", .straight)] {
            let kept = try XCTUnwrap(EditorStyleDefaults.decode(Data(#"{"arrowStyle":"\#(name)"}"#.utf8)))
            XCTAssertEqual(kept.arrowStyle, style)
            XCTAssertEqual(EditorStyleDefaults.decode(kept.json)?.arrowStyle, style)
        }
    }

    func testBothBlursAreOfferedAndEachSelectionShowsItsOwn() throws {
        XCTAssertEqual(EditorTools.redactionStyles.map(\.style), [.pixelate, .secureBlur, .blur, .blackOut])
        XCTAssertEqual(Set(EditorTools.redactionStyles.map(\.kind)).count, EditorTools.redactionStyles.count)
    }
}
