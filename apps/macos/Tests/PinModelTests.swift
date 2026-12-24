import XCTest
@testable import NotBoringScreenshot

final class PinModelTests: XCTestCase {
    private var m = PinModel(pointSize: CGSize(width: 200, height: 100), origin: CGPoint(x: 100, y: 100))
    private let vf = CGRect(x: 0, y: 0, width: 1440, height: 875)

    func testStartsAtNaturalSizeOpaqueAndUnzoomed() {
        XCTAssertEqual(m.frame, CGRect(x: 100, y: 100, width: 200, height: 100))
        XCTAssertEqual(m.opacity, 1.0); XCTAssertEqual(m.zoom, 1.0); XCTAssertFalse(m.isLocked)
    }

    func testOpacityClamps() { m.scroll(deltaY: -500); XCTAssertEqual(m.opacity, 0.2); m.scroll(deltaY: 500); XCTAssertEqual(m.opacity, 1.0) }

    func testScrollChangesOpacityGradually() {
        m.scroll(deltaY: -30); XCTAssertEqual(m.opacity, 0.7, accuracy: 1e-9)
    }

    func testZoomKeepsCentreAndClamps() {
        var m = PinModel(pointSize: CGSize(width: 200, height: 100), origin: CGPoint(x: 100, y: 100))
        m.zoomIn(); XCTAssertEqual(m.frame, CGRect(x: 90, y: 95, width: 220, height: 110))
        for _ in 0..<50 { m.zoomOut() }; XCTAssertEqual(m.zoom, 0.1, accuracy: 1e-9)
    }

    func testZoomInClampsAtFour() {
        for _ in 0..<60 { m.zoomIn() }
        XCTAssertEqual(m.zoom, 4.0, accuracy: 1e-9)
        XCTAssertEqual(m.frame.size, CGSize(width: 800, height: 400))
    }

    func testNudge() { m.nudge(dx: 10, dy: -1); XCTAssertEqual(m.frame.origin, CGPoint(x: 110, y: 99)) }

    func testMoveToKeepsSize() {
        m.zoomIn(); m.move(to: CGPoint(x: 5, y: 6))
        XCTAssertEqual(m.frame, CGRect(x: 5, y: 6, width: 220, height: 110))
    }

    func testAreaCaptureIsPinnedWhereItWasTaken() {
        let areaCapture = makeCapture(kind: .area, screenRect: CGRect(x: 300, y: 400, width: 400, height: 200))
        XCTAssertEqual(PinModel.initialOrigin(for: areaCapture, screenVisibleFrame: vf), areaCapture.screenRect!.origin)
    }

    func testOtherCapturesAreCentred() {   // 400x200 points in visible frame (0,0,1440,875)
        let windowCapture = makeCapture(kind: .window, pixelSize: CGSize(width: 800, height: 400), scale: 2)
        XCTAssertEqual(PinModel.initialOrigin(for: windowCapture, screenVisibleFrame: vf), CGPoint(x: 520, y: 337.5))
    }

    // MARK: Larger than the screen

    private let room = PinRoom(screen: CGSize(width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))

    func testACaptureLargerThanTheScreenOpensAsLargeAsFits() {
        XCTAssertEqual(room.zoom(for: CGSize(width: 1000, height: 8750)), 0.1, accuracy: 1e-9)
        XCTAssertEqual(room.zoom(for: CGSize(width: 1200, height: 16_384)), 875 / 16_384, accuracy: 1e-9, "below the least step")
        XCTAssertEqual(room.zoom(for: CGSize(width: 14_400, height: 300)), 0.1, accuracy: 1e-9)
    }

    func testAWholeScreenKeepsItsSize() {
        XCTAssertEqual(room.zoom(for: CGSize(width: 1440, height: 900)), 1)
        XCTAssertEqual(room.zoom(for: CGSize(width: 200, height: 100)), 1)
    }

    func testZoomFromAFittedSizeGoesByWholeSteps() {
        let size = CGSize(width: 1000, height: 16_000)
        var m = PinModel(pointSize: size, origin: CGPoint(x: 100, y: 0), zoom: 0.054)
        XCTAssertEqual(m.zoom, 0.054, accuracy: 1e-9); XCTAssertEqual(m.frame.width, 54, accuracy: 1e-6); XCTAssertEqual(m.frame.height, 864, accuracy: 1e-6)
        m.zoomIn()
        XCTAssertEqual(m.zoom, 0.1); XCTAssertEqual(m.frame, CGRect(x: 77, y: -368, width: 100, height: 1600), "about its centre")
        m.zoomIn()
        XCTAssertEqual(m.zoom, 0.2)
        for _ in 0..<5 { m.zoomOut() }
        XCTAssertEqual(m.zoom, 0.054, accuracy: 1e-9, "back to what fits, and no smaller")
        m.actualSize()
        XCTAssertEqual(m.zoom, 1); XCTAssertEqual(m.frame.size, size)
        var between = PinModel(pointSize: size, origin: .zero, zoom: 0.35)
        between.zoomOut()
        XCTAssertEqual(between.zoom, 0.3)
    }
}
