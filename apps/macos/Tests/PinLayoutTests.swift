import XCTest
@testable import NotBoringScreenshot

final class PinLayoutTests: XCTestCase {
    func testARoomyPinShowsAllFourControls() {
        let layout = PinLayout.controls(in: CGSize(width: 400, height: 300))
        XCTAssertEqual(layout.close, CGRect(x: 10, y: 268, width: 22, height: 22), "top left")
        XCTAssertEqual(layout.lock, CGRect(x: 368, y: 268, width: 22, height: 22), "top right")
        XCTAssertEqual(layout.size, CGRect(x: 176, y: 270, width: 49, height: 18), "top centre, level with the buttons")
        XCTAssertEqual(layout.drag, CGRect(x: 174, y: 10, width: 52, height: 22), "bottom centre")
    }

    func testButtonsMatchTheCardsCornerButtons() {
        XCTAssertEqual(PinLayout.buttonDiameter, ThumbnailView.cornerButtonSize)
    }

    func testANarrowPinDropsTheSizeReadout() {
        let layout = PinLayout.controls(in: CGSize(width: 100, height: 300))
        XCTAssertNotNil(layout.close)
        XCTAssertNotNil(layout.lock)
        XCTAssertNil(layout.size)
        XCTAssertNotNil(layout.drag)
        XCTAssertNotNil(PinLayout.controls(in: CGSize(width: PinLayout.minimumWidthForReadout, height: 300)).size)
        XCTAssertNil(PinLayout.controls(in: CGSize(width: PinLayout.minimumWidthForReadout - 1, height: 300)).size)
    }

    func testAShortPinDropsTheDragHandle() {
        let layout = PinLayout.controls(in: CGSize(width: 300, height: 60))
        XCTAssertNotNil(layout.close)
        XCTAssertNotNil(layout.size)
        XCTAssertNil(layout.drag)
        XCTAssertNotNil(PinLayout.controls(in: CGSize(width: 300, height: PinLayout.minimumHeightForDrag)).drag)
        XCTAssertNil(PinLayout.controls(in: CGSize(width: 300, height: PinLayout.minimumHeightForDrag - 1)).drag)
    }

    func testASmallPinCanOnlyBeClosedAndATinyOneShowsNothing() {
        XCTAssertEqual(PinLayout.controls(in: CGSize(width: 53, height: 33)), PinLayout(close: CGRect(x: 5, y: 6, width: 22, height: 22)))
        XCTAssertEqual(PinLayout.controls(in: CGSize(width: 60, height: 300)), PinLayout(close: CGRect(x: 5, y: 273, width: 22, height: 22)),
                       "no room for two buttons side by side")
        XCTAssertNil(PinLayout.controls(in: CGSize(width: 300, height: 40)).lock)
        XCTAssertNotNil(PinLayout.controls(in: PinLayout.minimumForButtons).lock)
        XCTAssertEqual(PinLayout.controls(in: CGSize(width: 31, height: 60)), .none)
        XCTAssertEqual(PinLayout.controls(in: CGSize(width: 8, height: 8)), .none)
    }

    func testControlsNeverOverlapOrLeaveThePin() {
        for width in stride(from: 8, through: 600, by: 7) {
            for height in stride(from: 8, through: 400, by: 9) {
                let size = CGSize(width: width, height: height)
                let layout = PinLayout.controls(in: size)
                let frames = [layout.close, layout.size, layout.lock, layout.drag].compactMap { $0 }
                for frame in frames {
                    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame), "\(frame) in \(size)")
                }
                for (i, a) in frames.enumerated() {
                    for b in frames[(i + 1)...] {
                        XCTAssertFalse(a.intersects(b), "\(a) and \(b) in \(size)")
                    }
                }
            }
        }
    }

    func testDragPictureIsFittedAndCentred() {
        let frame = PinDragHandle.dragFrame(imageSize: CGSize(width: 800, height: 400), around: CGPoint(x: 28, y: 12))
        XCTAssertEqual(frame.size, CGSize(width: 160, height: 80))
        XCTAssertEqual(frame.midX, 28)
        XCTAssertEqual(frame.midY, 12)
        let small = PinDragHandle.dragFrame(imageSize: CGSize(width: 40, height: 30), around: .zero)
        XCTAssertEqual(small.size, CGSize(width: 40, height: 30), "never enlarged")
    }
}
