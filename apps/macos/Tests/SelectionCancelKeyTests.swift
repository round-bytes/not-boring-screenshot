import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Stands in for the system-wide Esc hot key.
final class FakeCancelKey: CancelKeyRegistering {
    private(set) var handler: (() -> Void)?
    private(set) var enableCount = 0
    private(set) var disableCount = 0
    var isEnabled: Bool { handler != nil }
    var onEnable: (() -> Void)?

    func enable(_ handler: @escaping () -> Void) {
        onEnable?()
        enableCount += 1
        self.handler = handler
    }

    func disable() {
        disableCount += 1
        handler = nil
    }

    func press() { handler?() }
}

@MainActor
final class SelectionCancelKeyTests: XCTestCase {
    func testEscCancelsWithoutAnyPanelHavingTheKeyboard() async {
        let key = FakeCancelKey()
        let c = SelectionOverlayController(screens: { [] }, cancelKey: key)
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        XCTAssertTrue(key.isEnabled, "the key is armed as soon as a selection starts")
        key.press()
        let result = await task.value
        XCTAssertEqual(result, .cancelled)
    }

    func testEscIsGivenBackAsSoonAsTheSelectionEnds() async {
        let key = FakeCancelKey()
        let c = SelectionOverlayController(screens: { [] }, cancelKey: key)
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.cancel()
        _ = await task.value
        XCTAssertFalse(key.isEnabled)
    }

    func testEscIsGivenBackAfterASuccessfulSelection() async {
        let key = FakeCancelKey()
        let c = SelectionOverlayController(screens: { [] }, cancelKey: key)
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let task = Task { await c.select(mode: .area) }
        await Task.yield()
        c.mouseDown(at: CGPoint(x: 100, y: 100), screenFrame: screen, displayID: 1)
        c.mouseDragged(to: CGPoint(x: 300, y: 260))
        c.mouseUp()
        let result = await task.value
        if case .area = result {} else { XCTFail("expected an area, got \(result)") }
        XCTAssertFalse(key.isEnabled)
    }

    func testDismissDisablesTheKey() {
        let key = FakeCancelKey()
        let c = SelectionOverlayController(screens: { [] }, cancelKey: key)
        c.dismiss()
        XCTAssertFalse(key.isEnabled)
        XCTAssertGreaterThanOrEqual(key.disableCount, 1)
    }

    func testGuideLinesAreOffByDefault() {
        let c = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
        XCTAssertFalse(c.showsGuideLines)
    }

    func testCursorCoordinatesCountFromTheTopLeftOfTheScreen() {
        let screen = CGRect(x: 1440, y: -200, width: 1920, height: 1080)
        let top = SelectionCursor.coordinates(pointer: CGPoint(x: 1440, y: 880), screenFrame: screen)
        XCTAssertEqual(top.x, 0); XCTAssertEqual(top.y, 0)
        let p = SelectionCursor.coordinates(pointer: CGPoint(x: 2163.6, y: 644.2), screenFrame: screen)
        XCTAssertEqual(p.x, 723); XCTAssertEqual(p.y, 235)
    }

    func testCursorHotSpotIsTheCrossCentre() {
        let plain = SelectionCursor.cursor()
        XCTAssertEqual(plain.hotSpot, SelectionCursor.hotSpot)
        XCTAssertEqual(plain.image.size, SelectionCursor.size)
        let withPosition = SelectionCursor.cursor(coordinates: (x: 723, y: 236))
        XCTAssertEqual(withPosition.hotSpot, SelectionCursor.hotSpot)
        XCTAssertFalse(withPosition === plain)
    }

    func testRenderTheCursor() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        for (name, background) in [("dark", NSColor(white: 0.2, alpha: 1)), ("light", NSColor.white)] {
            let scale: CGFloat = 4
            let size = SelectionCursor.size
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            background.setFill()
            CGRect(origin: .zero, size: size).fill()
            SelectionCursor.cursor(coordinates: (x: 723, y: 236)).image.draw(in: CGRect(origin: .zero, size: size))
            NSGraphicsContext.restoreGraphicsState()
            let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("cursor-\(name).png"))
        }
    }
}
