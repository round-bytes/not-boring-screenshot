import XCTest
@testable import NotBoringScreenshot

final class OverlayLayoutTests: XCTestCase {
    private let vf = CGRect(x: 0, y: 0, width: 1440, height: 875)
    /// A card size of the test's own, so the arithmetic below does not move with the app's default.
    private let card = CGSize(width: 220, height: 140)

    func testEveryCardIsTheSameSizeWhateverTheCapture() {
        let f = OverlayLayout.frames(count: 3, visibleFrame: vf, side: .left)
        XCTAssertEqual(Set(f.map(\.size)), [OverlayLayout.cardSize])
        XCTAssertEqual(OverlayLayout.cardSize, CGSize(width: 210, height: 150))
        XCTAssertEqual(OverlayLayout.cardCornerRadius, 18)
    }

    func testACaptureCoversTheCardFromItsMiddle() {
        // Wider than the card: full height, the sides cut off.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 1000, height: 500), in: card), CGRect(x: -30, y: 0, width: 280, height: 140))
        // Taller than the card: full width, the top and the foot cut off.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 440, height: 1000), in: card), CGRect(x: 0, y: -180, width: 220, height: 500))
        // The card's own shape: all of it.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 2200, height: 1400), in: card), CGRect(x: 0, y: 0, width: 220, height: 140))
        // A small one is enlarged.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 55, height: 35), in: card), CGRect(origin: .zero, size: card))
    }

    /// A card does not keep all of a long capture for the little that shows.
    func testOfAVeryLongCaptureOnlyTheMiddleIsKept() {
        let tall = OverlayLayout.keptPart(of: CGSize(width: 420, height: 6000))
        XCTAssertEqual(tall, CGRect(x: 0, y: 2850, width: 420, height: 300))
        XCTAssertEqual(OverlayLayout.keptPart(of: CGSize(width: 6000, height: 300)), CGRect(x: 2790, y: 0, width: 420, height: 300))
        XCTAssertEqual(OverlayLayout.imageFrame(for: tall.size), CGRect(origin: .zero, size: OverlayLayout.cardSize))
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 800, height: 200), CGSize(width: 60, height: 40), .zero] {
            XCTAssertEqual(OverlayLayout.keptPart(of: size), CGRect(origin: .zero, size: size), "kept whole")
        }
    }

    func testCardsStandClearOfTheDockAndOfAHiddenOnesPlace() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let hidden = OverlayLayout.area(screenFrame: screen, visibleFrame: CGRect(x: 0, y: 0, width: 1470, height: 923))
        XCTAssertEqual(hidden, CGRect(x: 0, y: 60, width: 1470, height: 863))
        XCTAssertEqual(OverlayLayout.frames(count: 1, visibleFrame: hidden, side: .left), [CGRect(x: 40, y: 100, width: 210, height: 150)])
        let shown = CGRect(x: 0, y: 80, width: 1470, height: 843)
        XCTAssertEqual(OverlayLayout.area(screenFrame: screen, visibleFrame: shown), shown, "above a Dock that is there")
        // A display below the main one: its own foot counts.
        let below = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
        XCTAssertEqual(OverlayLayout.area(screenFrame: below, visibleFrame: below).minY, -1020)
    }

    func testImageFrameOfNothingIsEmpty() {
        XCTAssertEqual(OverlayLayout.imageFrame(for: .zero), .zero)
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 100, height: 100), in: .zero), .zero)
    }

    /// Callers pass the oldest first: the first frame is the bottom one, at
    /// the screen corner; newer cards stack above it.
    func testFramesStackUpFromBottomLeft() {             // visibleFrame (0,0,1440,875)
        let f = OverlayLayout.frames(count: 2, cardSize: card, visibleFrame: vf, side: .left)
        XCTAssertEqual(f[0], CGRect(x: 40, y: 40, width: 220, height: 140))
        XCTAssertEqual(f[1], CGRect(x: 40, y: 190, width: 220, height: 140))
    }

    func testRetiredFrameSlidesOffTowardItsSide() {
        let frame = CGRect(x: 20, y: 20, width: 220, height: 140)
        XCTAssertLessThan(OverlayLayout.retiredFrame(from: frame, side: .left).maxX, frame.minX)
        XCTAssertGreaterThan(OverlayLayout.retiredFrame(from: frame, side: .right).minX, frame.maxX)
    }

    func testRightSideAlignsToRightEdge() {
        let f = OverlayLayout.frames(count: 2, cardSize: card, visibleFrame: vf, side: .right)
        XCTAssertEqual(f[0].maxX, 1400)
        XCTAssertEqual(f[1].maxX, 1400)
    }

    func testVisibleFrameWithNonZeroOrigin() {           // secondary display at (-1920, 300): frames are offset by that origin
        let f = OverlayLayout.frames(count: 1, cardSize: card, visibleFrame: CGRect(x: -1920, y: 300, width: 1920, height: 1055), side: .left)
        XCTAssertEqual(f[0].origin, CGPoint(x: -1880, y: 340))
    }

    func testNoCardsNoFrames() {
        XCTAssertEqual(OverlayLayout.frames(count: 0, cardSize: card, visibleFrame: vf, side: .left), [])
        XCTAssertEqual(OverlayLayout.frames(count: -1, cardSize: card, visibleFrame: vf, side: .left), [])
    }
}
