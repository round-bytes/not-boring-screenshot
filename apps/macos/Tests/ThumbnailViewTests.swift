import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Builds the view off screen (no window), so nothing is shown during tests.
@MainActor
final class ThumbnailViewTests: XCTestCase {
    private func makeView(showsUpload: Bool = true) -> ThumbnailView {
        let view = ThumbnailView(captureID: UUID(), image: nil, size: CGSize(width: 220, height: 140), showsUpload: showsUpload)
        view.layoutSubtreeIfNeeded()
        return view
    }

    func testCornerButtonsReceiveClicks() {
        let view = makeView()
        view.showHoverForSnapshot(true)
        // Corner buttons are 24 points, inset 10: centres at 22 points from each edge.
        for point in [CGPoint(x: 22, y: 22), CGPoint(x: 198, y: 22), CGPoint(x: 22, y: 118), CGPoint(x: 198, y: 118)] {
            XCTAssertTrue(view.hitTest(point) is NSButton, "no button at \(point)")
        }
    }

    func testCentreButtonsReceiveClicks() {
        let view = makeView()
        view.showHoverForSnapshot(true)
        // Two 28-point capsules, 8 apart, about the centre.
        XCTAssertTrue(view.hitTest(CGPoint(x: 110, y: 70 + 18)) is NSButton)
        XCTAssertTrue(view.hitTest(CGPoint(x: 110, y: 70 - 18)) is NSButton)
    }

    func testButtonsKeepFixedColoursInAnyAppearance() throws {
        let view = makeView()
        let buttons = try XCTUnwrap(Optional(view.allButtons)).filter { $0 is CardButton }
        XCTAssertEqual(buttons.count, 6, "Copy, Save and four corners")
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            view.appearance = NSAppearance(named: name)
            view.layoutSubtreeIfNeeded()
            for button in buttons {
                XCTAssertEqual(button.layer?.backgroundColor, CardButton.fill.cgColor, "\(button.toolTip ?? button.title) in \(name.rawValue)")
                XCTAssertFalse(button.isBordered, "no system bezel or material that follows what is behind it")
                XCTAssertEqual(button.layer?.backgroundColor?.alpha, 1, "opaque, so the capture never shows through")
            }
        }
    }

    func testCapsulesAreTallerThanTheirPaddingAndCornersClearTheEdge() {
        let view = makeView()
        let capsules = view.allButtons.filter { $0.image == nil }
        XCTAssertEqual(Set(capsules.map(\.frame.size)), [ThumbnailView.centerButtonSize])
        XCTAssertEqual(ThumbnailView.centerButtonSize, CGSize(width: 60, height: 26))
        for button in view.allButtons where button.image != nil {
            XCTAssertEqual(button.frame.size, CGSize(width: 22, height: 22))
            XCTAssertEqual(ThumbnailView.cornerButtonSize, 22)
            let frame = button.convert(button.bounds, to: view)
            XCTAssertEqual(min(frame.minX, view.bounds.maxX - frame.maxX), 10, accuracy: 0.5)
            XCTAssertEqual(min(frame.minY, view.bounds.maxY - frame.maxY), 10, accuracy: 0.5)
        }
    }

    func testCardIsRounded() {
        XCTAssertEqual(makeView().layer?.cornerRadius, OverlayLayout.cardCornerRadius)
        XCTAssertEqual(OverlayLayout.cardCornerRadius, 18)
    }

    func testClicksElsewhereReachTheThumbnail() {
        let view = makeView()
        XCTAssertTrue(view.hitTest(CGPoint(x: 60, y: 70)) === view)
    }

    func testEscapeClosesTheThumbnail() throws {
        let view = makeView()
        let delegate = RecordingThumbnailDelegate()
        view.delegate = delegate
        let esc = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                 windowNumber: 0, context: nil, characters: "\u{1b}",
                                                 charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        view.keyDown(with: esc)
        view.cancelOperation(nil)
        XCTAssertEqual(delegate.calls, ["escape", "escape"], "Esc and cancelOperation each close the thumbnail")
    }
}

@MainActor
final class RecordingThumbnailDelegate: ThumbnailViewDelegate {
    private(set) var calls: [String] = []
    func thumbnailCopy(_ id: UUID) { calls.append("copy") }
    func thumbnailSave(_ id: UUID) { calls.append("save") }
    func thumbnailClose(_ id: UUID) { calls.append("close") }
    func thumbnailPin(_ id: UUID) { calls.append("pin") }
    func thumbnailAnnotate(_ id: UUID) { calls.append("annotate") }
    func thumbnailTrim(_ id: UUID) { calls.append("trim") }
    func thumbnailOpen(_ id: UUID) { calls.append("open") }
    func thumbnailUpload(_ id: UUID) { calls.append("upload") }
    func thumbnailCancel(_ id: UUID) { calls.append("cancel") }
    func thumbnailCancelUpload(_ id: UUID) { calls.append("cancelUpload") }
    func thumbnailMenu(_ id: UUID) -> NSMenu { NSMenu() }
    func thumbnailHoverChanged(_ id: UUID, isInside: Bool) {}
    func thumbnailDragFileURL(_ id: UUID) -> URL? { nil }
    func thumbnailDragEnded(_ id: UUID, operation: NSDragOperation) {}
    func thumbnailEscape(_ id: UUID) { calls.append("escape") }
}
