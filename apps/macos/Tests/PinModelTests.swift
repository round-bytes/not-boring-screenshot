import XCTest
@testable import NotBoringScreenshot

final class PinModelTests: XCTestCase {
    private var m = PinModel(pointSize: CGSize(width: 200, height: 100), origin: CGPoint(x: 100, y: 100))
    private let vf = CGRect(x: 0, y: 0, width: 1440, height: 875)

    func testStartsAtNaturalSizeOpaqueAndUnzoomed() {
        XCTAssertEqual(m.frame, CGRect(x: 100, y: 100, width: 200, height: 100))
        XCTAssertEqual(m.opacity, 1.0); XCTAssertEqual(m.zoom, 1.0); XCTAssertFalse(m.isLocked)
    }

    func testOpacityClamps() { m.setOpacity(0); XCTAssertEqual(m.opacity, 0.2); m.setOpacity(5); XCTAssertEqual(m.opacity, 1.0) }

    func testScrollingResizesByAFifthAStepAboutTheCentre() {
        m.scroll(steps: 1)
        XCTAssertEqual(m.zoom, 1 / 1.2, accuracy: 1e-9)
        XCTAssertEqual(m.frame, CGRect(x: 117, y: 109, width: 167, height: 83), "up is smaller, on whole points")
        m.scroll(steps: 1)
        XCTAssertEqual(PinSizeReadout.text(zoom: m.zoom), "69%")
        m.scroll(steps: -2)
        XCTAssertEqual(m.zoom, 1, accuracy: 1e-9)
        XCTAssertEqual(m.frame, CGRect(x: 100, y: 100, width: 200, height: 100), "and back where it was")
        m.scroll(steps: -1)
        XCTAssertEqual(m.frame.size, CGSize(width: 240, height: 120))
        XCTAssertEqual(m.opacity, 1, "scrolling leaves the opacity alone")
        for _ in 0..<40 { m.scroll(steps: 1) }
        XCTAssertEqual(m.zoom, 0.1, accuracy: 1e-9)
        m.isLocked = true
        m.scroll(steps: -1)
        XCTAssertEqual(m.zoom, 0.1, accuracy: 1e-9, "not while it is locked")
    }

    func testAPinIsAlwaysOnWholePoints() {
        // A window asked to start between two points comes out a point larger.
        var m = PinModel(pointSize: CGSize(width: 401, height: 300), origin: CGPoint(x: 519.5, y: 311.5))
        XCTAssertEqual(m.frame, CGRect(x: 520, y: 312, width: 401, height: 300))
        for _ in 0..<3 {
            m.zoomIn(); XCTAssertEqual(m.frame, m.frame.integral)
            m.actualSize()
            XCTAssertEqual(m.frame, CGRect(x: 520, y: 312, width: 401, height: 300), "never creeps")
        }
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

    func testOtherCapturesOpenALittleAboveTheMiddle() {
        let visible = CGRect(x: 0, y: 0, width: 1470, height: 923)
        func origin(_ width: CGFloat, _ height: CGFloat) -> CGPoint {
            PinModel.initialOrigin(for: makeCapture(kind: .window, pixelSize: CGSize(width: width * 2, height: height * 2), scale: 2), screenVisibleFrame: visible)
        }
        XCTAssertEqual(origin(400, 250), CGPoint(x: 535, y: 410))
        XCTAssertEqual(origin(600, 400), CGPoint(x: 435, y: 335))
        XCTAssertEqual(origin(400, 900), CGPoint(x: 535, y: 23), "not under the menu bar")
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
