import XCTest
@testable import NotBoringScreenshot

/// Which of the app's own windows a capture keeps. No window is shown.
@MainActor
final class CaptureVisibilityTests: XCTestCase {
    private final class MarkedPanel: NSPanel, AppearsInCaptures {}

    private func window(_ style: NSWindow.StyleMask) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 120), styleMask: style, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        return w
    }

    func testTitledWindowsAppearInCaptures() {
        XCTAssertTrue(CaptureVisibility.appearsInCaptures(window([.titled, .closable])))
        XCTAssertTrue(CaptureVisibility.appearsInCaptures(window([.titled, .closable, .resizable, .fullSizeContentView])))
    }

    func testBorderlessChromeDoesNot() {
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(window([.borderless])))
        let panel = NSPanel(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(panel))
    }

    func testAMarkedBorderlessWindowDoes() {
        let panel = MarkedPanel(contentRect: .init(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
        XCTAssertTrue(CaptureVisibility.appearsInCaptures(panel))
    }

    func testPinsAreMarkedAndCaptureChromeIsNot() {
        XCTAssertTrue((PinPanel.self as AnyClass) is AppearsInCaptures.Type)
        XCTAssertFalse((QuickAccessPanel.self as AnyClass) is AppearsInCaptures.Type)
        // Freeze screen and the magnifier are drawn inside this one.
        XCTAssertFalse((SelectionPanel.self as AnyClass) is AppearsInCaptures.Type)
    }

    func testOnlyVisibleWindowsAreListed() {
        XCTAssertTrue(CaptureVisibility.capturedWindowIDs(among: [window([.titled]), window([.borderless])]).isEmpty)
    }
}
