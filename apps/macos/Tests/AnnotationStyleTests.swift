import XCTest
@testable import NotBoringScreenshot

/// The arrow and text styles the editor offers.
@MainActor
final class AnnotationStyleTests: XCTestCase {
    func testTheFourArrowAndSevenTextStylesAreOffered() {
        XCTAssertEqual(EditorTopBar.arrowStyles.map(\.style), [.tapered, .curved, .straight, .double])
        XCTAssertEqual(EditorTopBar.textStyles.map(\.style),
                       [.plain, .rounded, .monospaced, .outlined, .boxed, .roundedBoxed, .monospacedBoxed])
    }

    func testTypingUsesTheFontTheStyleIsDrawnIn() {
        let mono = TextEditingController.font(for: .monospacedBoxed, size: 20)
        XCTAssertTrue(mono.isFixedPitch)
        let rounded = TextEditingController.font(for: .rounded, size: 20)
        XCTAssertNotEqual(rounded.fontName, NSFont.systemFont(ofSize: 20, weight: .semibold).fontName)
        XCTAssertEqual(TextEditingController.font(for: .outlined, size: 20).familyName, "Inter")
    }

    func testTheCurvedArrowIsRemembered() throws {
        let kept = try XCTUnwrap(EditorStyleDefaults.decode(Data(#"{"arrowStyle":"curved"}"#.utf8)))
        XCTAssertEqual(kept.arrowStyle, .curved)
        XCTAssertEqual(EditorStyleDefaults.decode(kept.json)?.arrowStyle, .curved)
    }

    func testBothBlursAreOfferedAndEachSelectionShowsItsOwn() throws {
        XCTAssertEqual(EditorTools.redactionStyles.map(\.style), [.pixelate, .secureBlur, .blur, .blackOut])
        XCTAssertEqual(Set(EditorTools.redactionStyles.map(\.kind)).count, EditorTools.redactionStyles.count)
    }
}
