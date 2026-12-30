import XCTest
@testable import NotBoringScreenshot

/// The measures of the panels over the screen, as docs/parity/ui-spec.md
/// gives them.
@MainActor
final class CapturePanelLookTests: XCTestCase {
    func testAllInOnesPanelsHaveTheirMeasuredSizes() {
        let modes = ModePanel(), size = SizePanel()
        size.show(CGSize(width: 560, height: 380), aspect: .freeform)
        XCTAssertEqual(modes.frame.size, CGSize(width: 456, height: 54))
        XCTAssertEqual(size.size.height, 54)
        XCTAssertEqual(size.size.width, 216, accuracy: 3)
        XCTAssertEqual(modes.buttons.map(\.frame.width), Array(repeating: 62, count: 7), "every name fits the usual width")
    }

    func testNoModeIsLitUntilOneIsHighlighted() {
        let panel = ModePanel()
        XCTAssertFalse(panel.buttons.contains(where: \.isLit))
        panel.highlighted = .timer
        XCTAssertEqual(panel.buttons.filter(\.isLit).map(\.mode), [.timer])
        panel.highlighted = nil
        XCTAssertFalse(panel.buttons.contains(where: \.isLit))
    }

    func testFourDigitsFitASizeField() {
        let text = NSAttributedString(string: "8888", attributes: [.font: Typography.sizeField]).size().width
        // A text field keeps two points either side of its text.
        XCTAssertLessThanOrEqual(text + 4, ChromeDrawing.sizeFieldWidth - 2 * ChromeDrawing.sizeFieldTextInset)
    }

    func testTheShapesOfferedAndTheirNames() {
        XCTAssertEqual(AspectLock.allCases.dropFirst().map(\.menuTitle),
                       ["1 : 1 (Square)", "5 : 4 (10 : 8)", "4 : 3", "7 : 5", "3 : 2 (6 : 4)", "16 : 10", "16 : 9", "9 : 16"])
        let controls = SizeControls(style: .row)
        let menu = controls.aspect.makeMenu()
        XCTAssertEqual(menu.items.prefix(2).map(\.isSeparatorItem), [false, true], "a line after Freeform")
    }

    func testTheScreenIsHalfDimmed() {
        XCTAssertEqual(ChromeDrawing.screenDim.alphaComponent, 0.5)
    }

    // MARK: A recording's controls

    func testTheControlsAreARowOfCells() throws {
        let panel = RecordingControlsPanel()
        panel.show(.recording, elapsed: 26)
        XCTAssertEqual(panel.size.height, 46)
        XCTAssertEqual(panel.size.width, 222, accuracy: 5)
        var x: CGFloat = 0
        for control in RecordingControl.allCases {
            let frame = try XCTUnwrap(panel.buttons[control]).frame
            XCTAssertEqual(frame.minX, x, "\(control) touches the one before it")
            x = frame.maxX
        }
        XCTAssertEqual(panel.grip.frame.minX, x)
        XCTAssertEqual(panel.grip.frame.maxX, panel.size.width)
    }

    func testALongerTimeMakesRoomForItself() {
        let panel = RecordingControlsPanel()
        panel.show(.recording, elapsed: 5)
        let short = panel.size.width
        panel.show(.recording, elapsed: 3700)
        XCTAssertGreaterThan(panel.size.width, short)
    }

    private let screen = StageScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 870))

    private func stage(_ rect: CGRect) throws -> (RecordingStage, RecordingControlsPanel) {
        let stage = RecordingStage(screens: { [screen] in [screen] })
        stage.showControls(beside: (rect, 1, screen.frame))
        stage.show(.recording, elapsed: 1)
        return (stage, try XCTUnwrap(stage.controls))
    }

    func testTheControlsStandBesideATallArea() throws {
        let gap = ChromeDrawing.recordingControlsGap
        let (_, right) = try stage(CGRect(x: 0, y: 0, width: 900, height: 870))
        XCTAssertEqual(right.frame.minX, 900 + gap); XCTAssertEqual(right.frame.midY, 435, accuracy: 1)
        let (_, left) = try stage(CGRect(x: 540, y: 0, width: 900, height: 870))
        XCTAssertEqual(left.frame.maxX, 540 - gap)
        let (_, below) = try stage(CGRect(x: 400, y: 300, width: 600, height: 400))
        XCTAssertEqual(below.frame.maxY, 300 - gap)
    }

    func testTheControlsStayWhereTheyAreDragged() throws {
        let (stage, controls) = try stage(CGRect(x: 400, y: 300, width: 600, height: 400))
        let from = controls.frame.origin
        controls.onMove?(CGPoint(x: from.x + 50, y: from.y - 20))
        XCTAssertEqual(controls.frame.origin, CGPoint(x: from.x + 50, y: from.y - 20))
        stage.show(.recording, elapsed: 3700)
        XCTAssertEqual(controls.frame.origin, CGPoint(x: from.x + 50, y: from.y - 20), "a longer time does not bring them back")
        controls.onMove?(CGPoint(x: 1400, y: 100))
        XCTAssertEqual(controls.frame.maxX, 1440, "never off the screen")
        stage.clear()
    }
}
