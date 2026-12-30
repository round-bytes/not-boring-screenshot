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
        // Corner buttons are 22 points, inset 6: centres at 17 points from each edge.
        for point in [CGPoint(x: 17, y: 17), CGPoint(x: 203, y: 17), CGPoint(x: 17, y: 123), CGPoint(x: 203, y: 123)] {
            XCTAssertTrue(view.hitTest(point) is NSButton, "no button at \(point)")
        }
    }

    func testCentreButtonsReceiveClicks() {
        let view = makeView()
        view.showHoverForSnapshot(true)
        // Two 27-point capsules, 10 apart, about the centre.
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
                XCTAssertEqual(button.layer?.backgroundColor, CardButton.Surface.scrim.fill.cgColor, "\(button.toolTip ?? button.title) in \(name.rawValue)")
                XCTAssertFalse(button.isBordered, "no system bezel or material that follows what is behind it")
            }
        }
    }

    func testCapsulesAreTallerThanTheirPaddingAndCornersClearTheEdge() {
        let view = makeView()
        let capsules = view.allButtons.filter { $0.image == nil }
        XCTAssertEqual(capsules.map(\.frame.size), [CGSize(width: 52, height: 27), CGSize(width: 50, height: 27)], "as wide as their words")
        XCTAssertEqual(capsules[0].frame.minY - capsules[1].frame.maxY, 10, accuracy: 0.5)
        for button in view.allButtons where button.image != nil {
            XCTAssertEqual(button.frame.size, CGSize(width: 22, height: 22))
            XCTAssertEqual(ThumbnailView.cornerButtonSize, 22)
            let frame = button.convert(button.bounds, to: view)
            XCTAssertEqual(min(frame.minX, view.bounds.maxX - frame.maxX), 6, accuracy: 0.5)
            XCTAssertEqual(min(frame.minY, view.bounds.maxY - frame.maxY), 6, accuracy: 0.5)
        }
    }

    /// The buttons are see-through, so what they lie on is held to a middle
    /// grey: their ink reads over a white capture and over a black one.
    func testTheInkReadsOnTheButtonsOverAnyCapture() throws {
        for fill in [NSColor.white, .black, .systemYellow, .systemBlue] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 420, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(fill.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 420, height: 300))
            let under = try XCTUnwrap(CardBackdrop.image(from: XCTUnwrap(context.makeImage()), card: OverlayLayout.cardSize, scale: 2, look: .hover))
            let scrim = try XCTUnwrap(NSBitmapImageRep(cgImage: under).colorAt(x: 210, y: 150)?.usingColorSpace(.sRGB))
            let alpha = CardButton.Surface.scrim.fill.alphaComponent
            func luminance(_ parts: [CGFloat]) -> CGFloat {
                zip([0.2126, 0.7152, 0.0722], parts).reduce(0) { sum, part in
                    sum + part.0 * (part.1 <= 0.04045 ? part.1 / 12.92 : pow((part.1 + 0.055) / 1.055, 2.4))
                }
            }
            let button = luminance([scrim.redComponent, scrim.greenComponent, scrim.blueComponent].map { alpha + $0 * (1 - alpha) })
            let ink = luminance([CGFloat](repeating: CardButton.ink.whiteComponent, count: 3))
            XCTAssertGreaterThan((button + 0.05) / (ink + 0.05), 7, "\(fill)")
            // And the buttons stand out from the scrim.
            XCTAssertLessThan(max(scrim.redComponent, scrim.greenComponent, scrim.blueComponent), 0.85, "\(fill)")
            // One grey, however light the capture.
            if fill == .white || fill == .black { XCTAssertEqual(scrim.redComponent, CardBackdrop.hoverGrey, accuracy: 0.01) }
        }
    }

    /// Copy says it is done, and takes no second click meanwhile.
    func testCopyShowsACheckMark() throws {
        let view = makeView()
        view.showHoverForSnapshot(true)
        let copy = try XCTUnwrap(view.allButtons.first), width = copy.frame.width
        view.showCopied()
        view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(copy.image)
        XCTAssertEqual(copy.imagePosition, .imageOnly)
        XCTAssertEqual(copy.frame.width, width, "the button keeps its size")
        XCTAssertFalse(view.hitTest(CGPoint(x: 110, y: 70 + 18)) is NSButton)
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
    func thumbnailPreview(_ id: UUID) { calls.append("preview") }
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
