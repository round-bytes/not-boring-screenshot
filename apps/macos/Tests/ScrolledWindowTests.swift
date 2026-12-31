import AppKit
import ScreenCaptureKit
import XCTest
@testable import Openshot

/// A page is scrolled with other things over it, which are not in the picture.
final class ScrolledWindowTests: XCTestCase {
    private let area = CGRect(x: 100, y: 100, width: 800, height: 600)

    private func window(_ id: CGWindowID, _ frame: CGRect, layer: Int = 0, isVisible: Bool = true) -> StackedWindow {
        StackedWindow(id: id, frame: frame, layer: layer, isVisible: isVisible)
    }

    private var browser: StackedWindow { window(5, CGRect(x: 0, y: 30, width: 1400, height: 800)) }
    private var wallpaper: StackedWindow { window(9, CGRect(x: 0, y: 0, width: 1440, height: 900), layer: -2_147_483_624) }

    func testAVideoCallOverThePageIsLeftOut() {
        let call = window(1, CGRect(x: 700, y: 200, width: 300, height: 500), layer: 3)
        XCTAssertEqual(ScrolledWindow.andBehind(in: area, of: [call, browser, wallpaper]), [5, 9])
    }

    /// Even one that covers most of it, and an app's window at its edge.
    func testOnlyAnOrdinaryWindowThatFillsTheAreaIsScrolled() {
        let banner = window(1, area, layer: 25), notes = window(2, CGRect(x: 600, y: 0, width: 400, height: 900))
        XCTAssertEqual(ScrolledWindow.andBehind(in: area, of: [banner, notes, browser, wallpaper]), [5, 9])
    }

    func testWhatCannotBeSeenIsNotScrolled() {
        let ghost = window(1, area, isVisible: false)
        XCTAssertEqual(ScrolledWindow.andBehind(in: area, of: [ghost, browser]), [5])
    }

    func testOnTheDesktopNothingIsLeftOut() {
        XCTAssertNil(ScrolledWindow.andBehind(in: area, of: [wallpaper]))
        XCTAssertNil(ScrolledWindow.andBehind(in: area, of: [window(3, CGRect(x: 100, y: 100, width: 200, height: 200)), wallpaper]))
    }

    /// With real windows on the real screen, when the test may look at it.
    @MainActor
    func testTheStreamShowsThePageWithoutWhatFloatsOverIt() async throws {
        try XCTSkipUnless(CGPreflightScreenCaptureAccess(), "the screen may not be captured")
        let screen = try XCTUnwrap(NSScreen.main), id = try XCTUnwrap(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
        let rect = CGRect(x: screen.visibleFrame.minX + 60, y: screen.visibleFrame.minY + 60, width: 300, height: 200)
        func show(_ color: NSColor, _ frame: CGRect, _ level: NSWindow.Level) -> NSWindow {
            let window = Shown(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.backgroundColor = color
            window.level = level
            window.orderFrontRegardless()
            return window
        }
        let page = show(.blue, rect.insetBy(dx: -10, dy: -10), .normal)
        let call = show(.red, rect.insetBy(dx: 60, dy: 40), .floating)
        defer { [page, call].forEach { $0.close() } }
        try await Task.sleep(for: .milliseconds(300))
        let source = try await ScreenSources(hidesDesktopIcons: { false }).source(rect: rect, displayID: id)
        let came = expectation(description: "a frame")
        came.assertForOverFulfill = false
        let seen = Seen()
        source.frames.onVideo = { sample in
            guard sample.isWholeFrame, let picture = CMSampleBufferGetImageBuffer(sample), let frame = FramePump.packed(picture) else { return }
            seen.frame = frame
            came.fulfill()
        }
        try await source.frames.start()
        await fulfillment(of: [came], timeout: 5)
        await source.frames.stop()
        let frame = try XCTUnwrap(seen.frame), middle = (source.height / 2 * source.width + source.width / 2) * 4
        XCTAssertGreaterThan(frame[middle], 200, "the page's blue")
        XCTAssertLessThan(frame[middle + 2], 60, "the call's red")
    }

    private final class Shown: NSWindow, AppearsInCaptures {}
    private final class Seen: @unchecked Sendable { var frame: Data? }
}
