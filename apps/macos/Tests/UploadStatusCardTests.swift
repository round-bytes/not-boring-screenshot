import AppKit
import XCTest
@testable import NotBoringScreenshot

/// A card while its capture uploads, once the link is copied, and when the
/// upload failed. Built off screen (no window), except where clicks and fades
/// are watched.
@MainActor
final class UploadStatusCardTests: XCTestCase {
    private var hides: [(delay: TimeInterval, work: @MainActor () -> Void)] = []
    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        windows.forEach { $0.close() }
        windows = []
    }

    /// The card in a borderless window off to the side of every screen, so it
    /// counts as on screen and its animations run.
    private func onScreen(_ view: ThumbnailView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: view.frame.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()
        view.layoutSubtreeIfNeeded()
        windows.append(window)
        return window
    }

    /// The pointer comes onto the card.
    private func hover(_ view: ThumbnailView) throws {
        let window = try XCTUnwrap(view.window)
        view.mouseEntered(with: try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0,
                                                                     windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                                     trackingNumber: 0, userData: nil)))
    }

    /// A real press and release at `point` (in the card), part of a click of
    /// `count` clicks, sent through the window as AppKit would.
    private func click(_ view: ThumbnailView, at point: CGPoint, count: Int) throws {
        let window = try XCTUnwrap(view.window)
        let location = view.convert(point, to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: count, pressure: 1))
        }
        // A button tracks the mouse until it comes up: the release waits in
        // the queue for it, and is taken away if nobody tracked.
        NSApp.postEvent(try event(.leftMouseUp), atStart: true)
        window.sendEvent(try event(.leftMouseDown))
        while NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) != nil {}
    }

    private func centre(of button: NSButton, in view: ThumbnailView) -> CGPoint {
        let frame = frame(of: button, in: view)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    /// The layer's fade added last, if it has one now.
    private func fade(of view: NSView) -> CABasicAnimation? {
        view.layer?.animation(forKey: "opacity") as? CABasicAnimation
    }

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

        XCTAssertEqual(view.statusFont, Typography.uploadStatus, "the words' own size, not the badge's")
        XCTAssertEqual(Typography.uploadStatus, NSFont.systemFont(ofSize: Typography.cardSize, weight: .regular), "regular words")
        XCTAssertEqual(Icon.Place.cardStatus.weight, .regular, "the check mark at the words' weight")

        let cancel = try XCTUnwrap(view.allButtons.first { $0.toolTip == "Cancel Upload" })
        XCTAssertEqual(view.allButtons, [cancel], "the hover buttons are hidden meanwhile")
        XCTAssertEqual(cancel.accessibilityLabel(), "Cancel Upload")
        // A small disc, in the middle of a corner button's area, all of which takes the click.
        let disc = try XCTUnwrap(cancel as? UploadCancelButton).discFrame
        XCTAssertEqual(disc.size, CGSize(width: OverlayLayout.uploadCancelSize, height: OverlayLayout.uploadCancelSize))
        XCTAssertLessThanOrEqual(OverlayLayout.uploadCancelSize, 14, "smaller than the corner buttons")
        let cancelFrame = frame(of: cancel, in: view)
        XCTAssertEqual(cancelFrame.size, CGSize(width: ThumbnailView.cornerButtonSize, height: ThumbnailView.cornerButtonSize))
        XCTAssertEqual(view.bounds.maxX - cancelFrame.maxX, ThumbnailView.cornerInset, accuracy: 0.5)
        XCTAssertEqual(cancelFrame.minY, ThumbnailView.cornerInset, accuracy: 0.5, "in the bottom corner")
        for point in [CGPoint(x: cancelFrame.midX, y: cancelFrame.midY), CGPoint(x: cancelFrame.minX + 1, y: cancelFrame.minY + 1),
                      CGPoint(x: cancelFrame.maxX - 1, y: cancelFrame.maxY - 1)] {
            XCTAssertTrue(view.hitTest(point) === cancel, "\(point) is outside the disc, yet takes the click")
        }
        XCTAssertTrue(view.hitTest(CGPoint(x: 22, y: 118)) === view, "no hidden button takes a click")

        // A thin bar along the bottom, inside the card's inset, that ends short of the cancel's disc.
        let bar = view.uploadBarFrame
        XCTAssertEqual(bar.height, OverlayLayout.uploadBarLineWidth)
        XCTAssertLessThan(OverlayLayout.uploadBarLineWidth, OverlayLayout.progressLineWidth, "thinner than a GIF's ring")
        XCTAssertEqual(bar.midY, cancelFrame.midY, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(bar.minX, ThumbnailView.cornerInset)
        XCTAssertEqual(cancelFrame.midX - OverlayLayout.uploadCancelSize / 2 - bar.maxX, OverlayLayout.uploadBarGap, accuracy: 0.5)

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
        XCTAssertEqual((glyph.maxY + text.minY) / 2, view.bounds.midY, accuracy: 1, "glyph \(glyph) text \(text)")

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
        let line = NSLayoutManager().defaultLineHeight(for: Typography.uploadStatus)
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
        // From its own Upload, or from one after recording, a recording's
        // card shows how the upload goes, as a screenshot's does.
        for (media, badge) in [(MediaType.gif, "GIF"), (.video, "0:03")] {
            let view = ThumbnailView(captureID: UUID(), image: nil, size: CGSize(width: 220, height: 140), showsUpload: true,
                                     media: media, duration: 3)
            view.scheduleStatusEnd = { _, _ in {} }
            view.layoutSubtreeIfNeeded()
            view.setStatus(.uploading(0.25))
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.statusText, "Uploading…")
            XCTAssertEqual(view.allButtons.compactMap(\.toolTip), ["Cancel Upload"])
            XCTAssertTrue(view.subviews.last === view.statusCover, "the status covers the badge, which would sit under the bar")
            view.setStatus(.done(link: "https://example.com/s/one", isPublic: true))
            XCTAssertEqual(view.statusText, "Link copied")
            view.setStatus(.idle)
            XCTAssertEqual(view.badgeText, badge, "the badge is back")
            XCTAssertTrue(view.allButtons.contains { $0.toolTip == "Upload (⌘U)" }, "\(media)")
        }
    }

    // MARK: VoiceOver

    func testEachNewStatusIsAnnouncedOnce() {
        let view = makeView()
        var said: [String] = []
        view.announce = { said.append($0) }
        view.setStatus(.uploading(0))
        view.setStatus(.uploading(0.5))
        view.setStatus(.uploading(0.9))
        XCTAssertEqual(said, ["Uploading…"], "progress is not news")
        view.setStatus(.done(link: "https://example.com/s/one", isPublic: true))
        XCTAssertEqual(said, ["Uploading…", "Link copied"])
        view.setStatus(.idle)
        view.setStatus(.failed("Google Drive is full."))
        view.setStatus(.failed("Google Drive is full."))
        XCTAssertEqual(said, ["Uploading…", "Link copied", "Google Drive is full."])
        view.setStatus(.idle)
        XCTAssertEqual(said.count, 3, "nothing is said as it goes")
    }

    // MARK: Over any capture

    /// The words are white on the capture's blurred copy under the status's
    /// dim. Over a white capture that must still reach 4.5:1, measured from
    /// the drawn pixels beside the words; over a black one it is darker still.
    /// Measured from the view's cached copy, as `cacheDisplay` draws it.
    func testTheWordsReadOverAWhiteCaptureAndABlackOne() throws {
        for (name, fill) in [("white", NSColor.white), ("black", NSColor.black)] {
            for status in [CardStatus.uploading(0.4), .done(link: "https://example.com/s/one", isPublic: true)] {
                let ratio = try Self.contrast(over: fill, status)
                XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name), \(status)")
            }
        }
    }

    /// The cancel's disc is clearly dimmer than the words, over a white
    /// capture and a black one, and its cross still reads on it.
    func testTheCancelIsDimmerThanTheWords() throws {
        for fill in [NSColor.white, .black] {
            let (disc, cross) = try Self.cancelColours(over: fill)
            let words = Self.luminance(try XCTUnwrap(OverlayLayout.cardInk.usingColorSpace(.sRGB)))
            XCTAssertLessThan(Self.luminance(disc), words * 0.6, "\(fill): the disc \(disc)")
            let (a, b) = (Self.luminance(disc), Self.luminance(cross))
            XCTAssertGreaterThanOrEqual((max(a, b) + 0.05) / (min(a, b) + 0.05), 3, "\(fill): the cross on the disc")
        }
    }

    /// The colours of the cancel's disc and of its cross as drawn, on a card
    /// over a capture filled with `fill`.
    private static func cancelColours(over fill: NSColor) throws -> (disc: NSColor, cross: NSColor) {
        let (view, rep) = try drawn(over: fill, .uploading(0.4))
        let cancel = try XCTUnwrap(view.allButtons.first as? UploadCancelButton)
        let disc = cancel.convert(cancel.discFrame, to: view)
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        func colour(_ point: CGPoint) throws -> NSColor {
            try XCTUnwrap(rep.colorAt(x: Int(point.x * scale), y: Int((view.bounds.height - point.y) * scale))?.usingColorSpace(.sRGB))
        }
        // Beside the cross, inside the disc; and the cross's middle.
        return (try colour(CGPoint(x: disc.midX + disc.width * 0.32, y: disc.midY)), try colour(CGPoint(x: disc.midX, y: disc.midY)))
    }

    /// A card over a capture filled with `fill`, showing `status`, and its
    /// cached copy.
    private static func drawn(over fill: NSColor, _ status: CardStatus) throws -> (ThumbnailView, NSBitmapImageRep) {
        let image = NSImage(size: CGSize(width: 1440, height: 900), flipped: false) { rect in
            fill.setFill()
            rect.fill()
            return true
        }
        let view = ThumbnailView(captureID: UUID(), image: image, size: OverlayLayout.cardSize, showsUpload: true)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: view.frame.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.setStatus(status)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return (view, rep)
    }

    /// The contrast of the words' ink with the status's backdrop beside them,
    /// on a card over a capture filled with `fill`.
    static func contrast(over fill: NSColor, _ status: CardStatus) throws -> Double {
        let image = NSImage(size: CGSize(width: 1440, height: 900), flipped: false) { rect in
            fill.setFill()
            rect.fill()
            return true
        }
        let view = ThumbnailView(captureID: UUID(), image: image, size: OverlayLayout.cardSize, showsUpload: true)
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: view.frame.size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = view
        view.setStatus(status)
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        // Beside the words, level with them: the backdrop alone.
        let text = view.statusTextFrame
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width
        let point = CGPoint(x: (text.minX - 6) * scale, y: (view.bounds.height - text.midY) * scale)
        let drawn = try XCTUnwrap(rep.colorAt(x: Int(point.x), y: Int(point.y))?.usingColorSpace(.sRGB))
        let ink = try XCTUnwrap(OverlayLayout.cardInk.usingColorSpace(.sRGB))
        let (a, b) = (luminance(ink), luminance(drawn))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// WCAG relative luminance.
    static func luminance(_ color: NSColor) -> Double {
        func channel(_ c: CGFloat) -> Double {
            let c = Double(c)
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
    }

    // MARK: Clicks

    func testOnlyTheFirstClickOfADoubleClickUploadsOrCancels() throws {
        let view = makeView()
        let delegate = RecordingThumbnailDelegate()
        view.delegate = delegate
        _ = onScreen(view)
        try hover(view)
        let upload = try XCTUnwrap(view.allButtons.first { $0.toolTip == "Upload (⌘U)" })
        let uploadPoint = centre(of: upload, in: view)
        try click(view, at: uploadPoint, count: 1)
        XCTAssertEqual(delegate.calls, ["upload"])
        try click(view, at: uploadPoint, count: 2)
        XCTAssertEqual(delegate.calls, ["upload"], "the second click of a double click does nothing")

        view.setStatus(.uploading(0))
        view.layoutSubtreeIfNeeded()
        let cancel = try XCTUnwrap(view.allButtons.first { $0.toolTip == "Cancel Upload" })
        let cancelPoint = centre(of: cancel, in: view)
        try click(view, at: cancelPoint, count: 2)
        XCTAssertEqual(delegate.calls, ["upload"], "a double click's second click on the cancel does nothing")
        try click(view, at: cancelPoint, count: 1)
        XCTAssertEqual(delegate.calls, ["upload", "cancelUpload"])

        // Cancelled: the second click of that double click lands on Upload again, and does nothing.
        view.setStatus(.idle)
        try click(view, at: uploadPoint, count: 2)
        XCTAssertEqual(delegate.calls, ["upload", "cancelUpload"])
    }

    func testAHoverButtonThatCannotBeSeenCannotBePressed() throws {
        let view = makeView()
        let delegate = RecordingThumbnailDelegate()
        view.delegate = delegate
        _ = onScreen(view)
        XCTAssertEqual(view.hoverAlpha, 0, "the pointer is elsewhere")
        for button in view.allButtons {
            XCTAssertFalse(view.hitTest(centre(of: button, in: view)) is NSButton, "\(button.toolTip ?? "")")
        }
        let upload = try XCTUnwrap(view.allButtons.first { $0.toolTip == "Upload (⌘U)" })
        try click(view, at: centre(of: upload, in: view), count: 1)
        XCTAssertEqual(delegate.calls, [])
        try hover(view)
        XCTAssertTrue(view.hitTest(centre(of: upload, in: view)) === upload)
    }

    // MARK: Fades

    /// Going into a status under the pointer: the hover scrim stays as it is
    /// while the status's backdrop comes in over it, so no frame is brighter
    /// than the card before or after.
    func testAStatusComesInOverTheHoverScrimWithoutAGap() throws {
        let view = makeView()
        _ = onScreen(view)
        try hover(view)
        XCTAssertEqual(view.hoverAlpha, 1)
        // Whatever moves from here on, the status moved.
        view.hoverLayerView.layer?.removeAllAnimations()
        view.setStatus(.uploading(0))
        XCTAssertEqual(view.hoverAlpha, 1, "the scrim does not go first")
        XCTAssertNil(fade(of: view.hoverLayerView), "nor fade while the backdrop comes in")
        XCTAssertEqual(view.statusCover.alphaValue, 1)
        if Motion.currentDuration > 0 {
            let fade = try XCTUnwrap(fade(of: view.statusCover))
            XCTAssertEqual((fade.fromValue as? NSNumber)?.doubleValue, 0)
            XCTAssertEqual(fade.duration, Motion.currentDuration)
        } else {
            XCTAssertNil(fade(of: view.statusCover), "Reduce Motion: at once")
        }
        // Covered meanwhile: none of its buttons takes a click.
        for point in [CGPoint(x: 22, y: 118), CGPoint(x: 198, y: 118), CGPoint(x: 22, y: 22), CGPoint(x: 110, y: 70)] {
            XCTAssertFalse(view.hitTest(point) is CardButton, "\(point)")
        }
    }

    /// Leaving a status with the pointer on the card: the scrim and its
    /// buttons are back before the backdrop goes.
    func testTheHoverScrimIsBackBeforeTheStatusGoes() throws {
        let view = makeView()
        _ = onScreen(view)
        try hover(view)
        view.setStatus(.uploading(0.5))
        view.hoverLayerView.layer?.removeAllAnimations()
        view.statusCover.layer?.removeAllAnimations()
        view.setStatus(.idle)
        XCTAssertEqual(view.hoverAlpha, 1)
        XCTAssertNil(fade(of: view.hoverLayerView), "already there: it does not come in from nothing")
        let upload = try XCTUnwrap(view.allButtons.first { $0.toolTip == "Upload (⌘U)" })
        XCTAssertTrue(view.hitTest(centre(of: upload, in: view)) === upload)
        XCTAssertEqual(view.statusCover.alphaValue, 0)
        if Motion.currentDuration > 0 {
            let fade = try XCTUnwrap(fade(of: view.statusCover))
            XCTAssertEqual((fade.fromValue as? NSNumber)?.doubleValue ?? 0, 1, accuracy: 0.001)
        } else {
            XCTAssertNil(fade(of: view.statusCover))
        }
    }

    /// A new upload's bar starts empty at once: a move of the last upload's
    /// bar still under way does not carry on into it.
    func testANewUploadsBarDoesNotRunBack() throws {
        let view = makeView()
        _ = onScreen(view)
        let status = try XCTUnwrap(view.statusCover as? UploadStatusView)
        view.setStatus(.uploading(0.2))
        view.setStatus(.uploading(0.7))
        if Motion.currentDuration > 0 {
            XCTAssertTrue(status.isBarMoving, "the bar moves on to 0.7")
        }
        view.setStatus(.failed("Upload failed."))
        view.setStatus(.uploading(0))
        XCTAssertFalse(status.isBarMoving, "nothing moves the new bar")
        XCTAssertEqual(try XCTUnwrap(view.uploadProgress), 0)
    }

    /// Once a status has gone, its cover is hidden, even when another status
    /// without a look comes before the fade ends: nothing of it, its cancel
    /// included, stays for VoiceOver.
    func testTheCoverIsHiddenOnceItHasFaded() throws {
        let view = makeView()
        _ = onScreen(view)
        view.setStatus(.uploading(0.5))
        view.setStatus(.idle)
        view.setStatus(.idle)
        let faded = expectation(description: "past the fade")
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.currentDuration + 0.3) { faded.fulfill() }
        wait(for: [faded], timeout: Motion.currentDuration + 5)
        XCTAssertTrue(view.statusCover.isHidden)
        XCTAssertEqual(view.allButtons.filter { $0.toolTip == "Cancel Upload" }, [])
    }

    func testTheRingStaysForAGifBeingMade() {
        let view = makeView(showsUpload: false, media: .video)
        view.setStatus(.making(0.3))
        XCTAssertEqual(view.progress ?? 0, 0.3, accuracy: 0.0001)
        XCTAssertNil(view.uploadProgress)
        XCTAssertNil(view.statusText)
    }
}
