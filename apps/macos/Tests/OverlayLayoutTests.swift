import XCTest
@testable import NotBoringScreenshot

final class OverlayLayoutTests: XCTestCase {
    private let vf = CGRect(x: 0, y: 0, width: 1440, height: 875)
    /// A card size of the test's own, so the arithmetic below does not move with the app's default.
    private let card = CGSize(width: 220, height: 140)

    func testEveryCardIsTheSameSizeWhateverTheCapture() {
        let f = OverlayLayout.frames(count: 3, visibleFrame: vf, side: .left)
        XCTAssertEqual(Set(f.map(\.size)), [OverlayLayout.cardSize])
        XCTAssertEqual(OverlayLayout.cardSize, CGSize(width: 240, height: 150))
        XCTAssertEqual(OverlayLayout.cardCornerRadius, 18)
    }

    func testImageIsFittedWholeAndCentred() {
        // Wider than the card: full width, centred vertically.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 1440, height: 900), in: card), CGRect(x: 0, y: 1.25, width: 220, height: 137.5))
        // Taller than the card: full height, centred horizontally.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 400, height: 1000), in: card), CGRect(x: 82, y: 0, width: 56, height: 140))
        // The card's own shape: covers it.
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 2200, height: 1400), in: card), CGRect(x: 0, y: 0, width: 220, height: 140))
    }

    /// Fitted whole it would be a hair: the card shows where it starts.
    func testOfAVeryLongCaptureTheStartIsShown() {
        let card = OverlayLayout.cardSize
        XCTAssertEqual(OverlayLayout.visiblePart(of: CGSize(width: 300, height: 6000)), CGSize(width: 300, height: 468.75))
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 300, height: 468.75)), CGRect(x: 72, y: 0, width: 96, height: 150))
        XCTAssertEqual(OverlayLayout.visiblePart(of: CGSize(width: 6000, height: 300)), CGSize(width: 750, height: 300))
        // Never above its real size.
        XCTAssertEqual(OverlayLayout.visiblePart(of: CGSize(width: 1440, height: 24)), CGSize(width: card.width, height: 24))
        // Nor over the card's edges, whatever its size.
        let small = CGSize(width: 120, height: 75), wide = OverlayLayout.visiblePart(of: CGSize(width: 9000, height: 300), in: small)
        XCTAssertEqual(OverlayLayout.imageFrame(for: wide, in: small), CGRect(origin: .zero, size: small))
    }

    func testOrdinaryCapturesAreShownWhole() {
        for size in [CGSize(width: 1440, height: 900), CGSize(width: 2000, height: 200), CGSize(width: 300, height: 1200), CGSize(width: 60, height: 40),
                     CGSize(width: 8, height: 100), .zero] {
            XCTAssertEqual(OverlayLayout.visiblePart(of: size), size)
        }
    }

    func testASmallCaptureIsNotEnlarged() {
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 60, height: 40), in: card), CGRect(x: 80, y: 50, width: 60, height: 40))
    }

    func testImageFrameOfNothingIsEmpty() {
        XCTAssertEqual(OverlayLayout.imageFrame(for: .zero), .zero)
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 100, height: 100), in: .zero), .zero)
    }

    func testImageFrameFollowsAnotherCardSize() {
        XCTAssertEqual(OverlayLayout.imageFrame(for: CGSize(width: 1000, height: 500), in: CGSize(width: 300, height: 200)),
                       CGRect(x: 0, y: 25, width: 300, height: 150))
    }

    /// Callers pass the oldest first: the first frame is the bottom one, at
    /// the screen corner; newer cards stack above it.
    func testFramesStackUpFromBottomLeft() {             // visibleFrame (0,0,1440,875)
        let f = OverlayLayout.frames(count: 2, cardSize: card, visibleFrame: vf, side: .left)
        XCTAssertEqual(f[0], CGRect(x: 20, y: 20, width: 220, height: 140))
        XCTAssertEqual(f[1], CGRect(x: 20, y: 172, width: 220, height: 140))
    }

    func testRetiredFrameSlidesOffTowardItsSide() {
        let frame = CGRect(x: 20, y: 20, width: 220, height: 140)
        XCTAssertLessThan(OverlayLayout.retiredFrame(from: frame, side: .left).maxX, frame.minX)
        XCTAssertGreaterThan(OverlayLayout.retiredFrame(from: frame, side: .right).minX, frame.maxX)
    }

    func testRightSideAlignsToRightEdge() {
        let f = OverlayLayout.frames(count: 2, cardSize: card, visibleFrame: vf, side: .right)
        XCTAssertEqual(f[0].maxX, 1420)
        XCTAssertEqual(f[1].maxX, 1420)
    }

    func testVisibleFrameWithNonZeroOrigin() {           // secondary display at (-1920, 300): frames are offset by that origin
        let f = OverlayLayout.frames(count: 1, cardSize: card, visibleFrame: CGRect(x: -1920, y: 300, width: 1920, height: 1055), side: .left)
        XCTAssertEqual(f[0].origin, CGPoint(x: -1900, y: 320))
    }

    func testNoCardsNoFrames() {
        XCTAssertEqual(OverlayLayout.frames(count: 0, cardSize: card, visibleFrame: vf, side: .left), [])
        XCTAssertEqual(OverlayLayout.frames(count: -1, cardSize: card, visibleFrame: vf, side: .left), [])
    }
}
