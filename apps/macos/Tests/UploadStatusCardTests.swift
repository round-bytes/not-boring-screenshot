import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A card while its capture uploads, once the link is copied, and when the
/// upload failed. Built off screen (no window).
@MainActor
final class UploadStatusCardTests: XCTestCase {
    private var hides: [(delay: TimeInterval, work: @MainActor () -> Void)] = []

    private func makeView(showsUpload: Bool = true, media: MediaType = .image) -> ThumbnailView {
        let view = ThumbnailView(captureID: UUID(), image: nil, size: CGSize(width: 220, height: 140), showsUpload: showsUpload, media: media)
        view.scheduleStatusEnd = { [unowned self] delay, work in
            hides.append((delay, work))
            return {}
        }
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func frame(of button: NSButton, in view: ThumbnailView) -> CGRect {
        button.convert(button.bounds, to: view)
    }

    func testUploadingShowsTheWordTheBarAndCancel() throws {
        let view = makeView()
        let delegate = RecordingThumbnailDelegate()
        view.delegate = delegate
        view.setStatus(.uploading(0.4))
        view.layoutSubtreeIfNeeded()

        XCTAssertEqual(view.statusText, "Uploading…")
        XCTAssertEqual(try XCTUnwrap(view.uploadProgress), 0.4, accuracy: 0.0001)
        XCTAssertNil(view.progress, "no ring: that is for a GIF being made")
        XCTAssertFalse(view.showsStatusGlyph)
        XCTAssertEqual(view.accessibilityValue() as? String, "Uploading…", "VoiceOver reads the status")

        let cancel = try XCTUnwrap(view.allButtons.first { $0.toolTip == "Cancel Upload" })
        XCTAssertEqual(view.allButtons, [cancel], "the hover buttons are hidden meanwhile")
        XCTAssertEqual(cancel.accessibilityLabel(), "Cancel Upload")
        XCTAssertTrue(cancel is CardButton, "the card's fixed colours")
        let cancelFrame = frame(of: cancel, in: view)
        XCTAssertEqual(cancelFrame.size, CGSize(width: ThumbnailView.cornerButtonSize, height: ThumbnailView.cornerButtonSize))
        XCTAssertEqual(view.bounds.maxX - cancelFrame.maxX, ThumbnailView.cornerInset, accuracy: 0.5)
        XCTAssertEqual(cancelFrame.minY, ThumbnailView.cornerInset, accuracy: 0.5, "in the bottom corner")
        XCTAssertTrue(view.hitTest(CGPoint(x: cancelFrame.midX, y: cancelFrame.midY)) === cancel)
        XCTAssertTrue(view.hitTest(CGPoint(x: 22, y: 118)) === view, "no hidden button takes a click")

        // A thin bar along the bottom, inside the card's inset, that ends at the cancel button.
        let bar = view.uploadBarFrame
        XCTAssertEqual(bar.height, OverlayLayout.progressLineWidth)
        XCTAssertEqual(bar.midY, cancelFrame.midY, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(bar.minX, ThumbnailView.cornerInset)
        XCTAssertEqual(cancelFrame.minX - bar.maxX, OverlayLayout.uploadBarGap, accuracy: 0.5)

        cancel.performClick(nil)
        XCTAssertEqual(delegate.calls, ["cancelUpload"])

        view.setStatus(.uploading(0.7))
        XCTAssertEqual(try XCTUnwrap(view.uploadProgress), 0.7, accuracy: 0.0001)
        XCTAssertEqual(hides.count, 0, "an upload under way never ends by itself")

        view.setStatus(.idle)
        XCTAssertNil(view.statusText)
        XCTAssertNil(view.uploadProgress)
        XCTAssertNil(view.accessibilityValue())
        XCTAssertEqual(view.allButtons.count, 6, "Copy, Save and the four corners are back")
    }

    func testDoneShowsLinkCopiedAndPrivateSaysSo() throws {
        let view = makeView()
        view.setStatus(.uploading(1))
        view.setStatus(.done(link: "https://example.com/s/one", isPublic: true))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.statusText, "Link copied")
        XCTAssertEqual(view.accessibilityValue() as? String, "Link copied")
        XCTAssertTrue(view.showsStatusGlyph)
        XCTAssertNil(view.uploadProgress, "no bar once it is done")
        XCTAssertEqual(view.allButtons, [], "no cancel, and the hover buttons stay hidden while it shows")

        // The check mark above the words, both centred.
        let glyph = try XCTUnwrap(view.statusGlyphFrame), text = view.statusTextFrame
        XCTAssertGreaterThan(glyph.minY, text.maxY, "above (the card is y-up)")
        XCTAssertEqual(glyph.midX, view.bounds.midX, accuracy: 1)
        XCTAssertEqual(text.midX, view.bounds.midX, accuracy: 1)
        XCTAssertEqual((glyph.maxY + text.minY) / 2, view.bounds.midY, accuracy: 1)

        view.setStatus(.done(link: "https://example.com/s/one", isPublic: false))
        XCTAssertEqual(view.statusText, "Link copied (private)")
        XCTAssertEqual(view.accessibilityValue() as? String, "Link copied (private)")
    }

    func testFailedShowsTheMessage() throws {
        let view = makeView()
        view.setStatus(.failed("No connection. Try again."))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.statusText, "No connection. Try again.")
        XCTAssertEqual(view.accessibilityValue() as? String, "No connection. Try again.")
        XCTAssertFalse(view.showsStatusGlyph)
        XCTAssertNil(view.uploadProgress)
        XCTAssertEqual(view.allButtons, [])
        XCTAssertEqual(view.statusTextFrame.midX, view.bounds.midX, accuracy: 1)
        XCTAssertEqual(view.statusTextFrame.midY, view.bounds.midY, accuracy: 1)

        // Wraps, to two lines at most, inside the card.
        let line = NSLayoutManager().defaultLineHeight(for: Typography.cardStatus)
        view.setStatus(.failed(String(repeating: "A message that goes on ", count: 10)))
        view.layoutSubtreeIfNeeded()
        let text = view.statusTextFrame
        XCTAssertGreaterThan(text.height, line * 1.5, "two lines")
        XCTAssertLessThan(text.height, line * 2.5, "not three")
        // A text field's frame reaches a point past its text on each side.
        XCTAssertTrue(view.bounds.insetBy(dx: OverlayLayout.statusTextInset - 1.5, dy: 0).contains(text), "\(text) in \(view.bounds)")
    }

    func testDoneAndFailedEndAfterTheStatusTimeAndTheHoverButtonsComeBack() throws {
        let view = makeView()
        for status in [CardStatus.done(link: "https://example.com/s/one", isPublic: true), .failed("Upload failed.")] {
            hides = []
            view.setStatus(status)
            XCTAssertEqual(hides.map(\.delay), [OverlayLayout.statusShowTime])
            XCTAssertNotNil(view.statusText)
            hides.first?.work()
            XCTAssertNil(view.statusText, "\(status) ends")
            XCTAssertNil(view.accessibilityValue())
            XCTAssertEqual(view.allButtons.count, 6)
        }
    }

    func testANewStatusCallsOffTheEndOfTheLastOne() {
        let view = makeView()
        var cancelled = 0
        view.scheduleStatusEnd = { _, _ in { cancelled += 1 } }
        view.setStatus(.failed("Upload failed."))
        view.setStatus(.uploading(0))
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(view.statusText, "Uploading…", "an old end does not hide the new status")
    }

    func testARecordingsCardShowsTheUploadToo() throws {
        // A recording's card has no upload button, yet one uploaded after
        // recording shows how it goes.
        let view = makeView(showsUpload: false, media: .gif)
        view.setStatus(.uploading(0.25))
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.statusText, "Uploading…")
        XCTAssertEqual(view.allButtons.compactMap(\.toolTip), ["Cancel Upload"])
        XCTAssertNil(view.badgeText, "the badge would sit under the bar")
        view.setStatus(.idle)
        XCTAssertEqual(view.badgeText, "GIF")
    }

    func testTheRingStaysForAGifBeingMade() {
        let view = makeView(showsUpload: false, media: .video)
        view.setStatus(.making(0.3))
        XCTAssertEqual(view.progress ?? 0, 0.3, accuracy: 0.0001)
        XCTAssertNil(view.uploadProgress)
        XCTAssertNil(view.statusText)
    }
}
