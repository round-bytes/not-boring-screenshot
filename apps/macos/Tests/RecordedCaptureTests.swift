import AppKit
import AVFoundation
import XCTest
@testable import NotBoringScreenshot

/// A recording as a capture: its card, its file, its place in the history.
@MainActor
final class RecordedCaptureTests: XCTestCase {
    private var tmp: URL!
    private var saved: URL!
    private var pasteboard: NSPasteboard!
    private var panel: FakeSavePanel!
    private var suiteName: String!
    private var settings: AppSettings!
    private var store: CaptureStore!

    override func setUp() async throws {
        tmp = try makeTempFolder("RecordedCaptureTests")
        saved = tmp.appendingPathComponent("Saved", isDirectory: true)
        try FileManager.default.createDirectory(at: saved, withIntermediateDirectories: true)
        store = CaptureStore(root: tmp.appendingPathComponent("Captures", isDirectory: true))
        pasteboard = makeTestPasteboard()
        panel = FakeSavePanel()
        suiteName = "RecordedCaptureTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = saved
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// A recording whose file holds `bytes`: enough where nobody plays it.
    private func recording(_ media: MediaType = .video, duration: TimeInterval? = 65, bytes: String = "a movie") throws -> Capture {
        let id = UUID(), url = store.newFileURL(id: id, media: media)
        try Data(bytes.utf8).write(to: url)
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: 640, height: 360), scale: 2, kind: .recording, screenRect: nil, displayID: 1,
                       createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedURL: nil, media: media, duration: duration)
    }

    private func makeActions(copies: DragCopyJanitor? = nil) -> CaptureActions {
        CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: panel, exportCopies: copies)
    }

    private func makeController(hooks: FakeHooks) -> QuickAccessController {
        QuickAccessController(settings: settings, actions: makeActions(), hooks: hooks)
    }

    // MARK: The capture

    func testImageCapturesDefaultToImageMedia() {
        let capture = Capture(id: UUID(), fileURL: tmp, pixelSize: .zero, scale: 1, kind: .area, screenRect: nil, displayID: 1, createdAt: Date(),
                              savedURL: nil)
        XCTAssertEqual(capture.media, .image)
        XCTAssertNil(capture.duration)
        XCTAssertEqual(store.newFileURL(id: capture.id).pathExtension, "png")
        XCTAssertEqual(MediaType.allCases.map(\.fileExtension), ["png", "mp4", "gif"])
    }

    func testARewrittenRecordingStaysARecording() throws {
        let capture = try recording().rewritten(pixelSize: CGSize(width: 100, height: 50))
        XCTAssertEqual(capture.media, .video)
        XCTAssertEqual(capture.duration, 65)
    }

    func testPosterFrameOfAMovie() async throws {
        let movie = tmp.appendingPathComponent("a.mp4"), gif = tmp.appendingPathComponent("a.gif")
        try await TestMedia.writeMovie(to: movie, tones: [.warm, .cool, .grey])
        try TestMedia.writeGIF(to: gif, tones: [.cool, .warm])
        let frame = try PosterFrame.image(for: movie, media: .video)
        XCTAssertEqual(CGSize(width: frame.width, height: frame.height), CGSize(width: 320, height: 180))
        try TestMedia.assertTone(frame, .warm)
        try TestMedia.assertTone(try PosterFrame.image(for: gif, media: .gif), .cool)
        // A small copy for a card keeps the shape.
        let small = try PosterFrame.image(for: movie, media: .video, maxPixels: 160)
        XCTAssertEqual(CGSize(width: small.width, height: small.height), CGSize(width: 160, height: 90))
        XCTAssertThrowsError(try PosterFrame.image(for: tmp.appendingPathComponent("none.mp4"), media: .video))
    }

    // MARK: The card

    private func card(_ media: MediaType, duration: TimeInterval?, delegate: ThumbnailViewDelegate? = nil) -> ThumbnailView {
        let view = ThumbnailView(captureID: UUID(), image: NSImage(cgImage: makeTestImage(), size: CGSize(width: 20, height: 10)),
                                 size: OverlayLayout.cardSize, showsUpload: false, media: media, duration: duration)
        view.delegate = delegate
        view.layoutSubtreeIfNeeded()
        return view
    }

    func testRecordingThumbnailHasNoAnnotateOrPin() throws {
        let calls = RecordingThumbnailDelegate()
        for media in [MediaType.video, .gif] {
            let view = card(media, duration: 3, delegate: calls)
            // ⌘E and the corner button cut a video; a GIF has neither.
            XCTAssertEqual(view.allButtons.compactMap(\.toolTip), ["Copy (⌘C)", "Save (⌘S)", "Close (⌘W)"] + (media == .video ? ["Trim (⌘E)"] : []) + ["Preview (Space)"])
            XCTAssertEqual(view.performKeyEquivalent(with: keyEvent("e", .command)), media == .video)
        }
        XCTAssertEqual(calls.calls, ["trim"])
        XCTAssertEqual(card(.image, duration: nil).allButtons.count, 5, "a screenshot's card is as before")

        let controller = makeController(hooks: FakeHooks(isCloudAvailable: false))
        defer { controller.closeAll() }
        let movie = try recording()
        controller.present(movie)
        let titles = controller.thumbnailMenu(movie.id).items.map(\.title)
        XCTAssertEqual(titles, ["Copy", "Save", "Save As…", "", "Trim…", "", "Delete", "Close", "Close All"], "no Upload without a cloud")
        XCTAssertFalse(controller.makeThumbnail(for: movie, size: OverlayLayout.cardSize).showsUpload)
    }

    /// The eye at the top right, the scissors at the bottom left, where the
    /// length is until the pointer comes.
    func testARecordingsCardHasPreviewAndTrimInTheirCorners() throws {
        let calls = RecordingThumbnailDelegate(), view = card(.video, duration: 65, delegate: calls)
        let inset = ThumbnailView.cornerInset, side = ThumbnailView.cornerButtonSize
        func frame(_ tip: String) throws -> CGRect {
            let button = try XCTUnwrap(view.allButtons.first { $0.toolTip == tip })
            return button.convert(button.bounds, to: view)
        }
        XCTAssertEqual(try frame("Preview (Space)"), CGRect(x: view.bounds.maxX - inset - side, y: view.bounds.maxY - inset - side, width: side, height: side))
        XCTAssertEqual(try frame("Trim (⌘E)"), CGRect(x: inset, y: inset, width: side, height: side))
        XCTAssertEqual(view.badgeOpacity, 1)
        view.showHoverForSnapshot(true)
        XCTAssertEqual(view.badgeOpacity, 0, "the buttons are there now")
        view.allButtons.first { $0.toolTip == "Preview (Space)" }?.performClick(nil)
        XCTAssertEqual(calls.calls, ["preview"])
    }

    /// Space belongs to the card only while the pointer is on it, and the
    /// preview goes with the pointer.
    func testSpacePreviewsTheCardUnderThePointer() throws {
        let controller = makeController(hooks: FakeHooks(isCloudAvailable: false)), keys = FakeChordRegistrar()
        controller.previewKey = keys
        defer { controller.closeAll() }
        let movie = try recording(), other = try recording()
        controller.present(movie)
        controller.present(other)
        XCTAssertTrue(keys.registered.isEmpty, "typing elsewhere is left alone")

        controller.thumbnailHoverChanged(movie.id, isInside: true)
        XCTAssertEqual(keys.registered.map(\.keyCode), [49])
        keys.registered.first?.action()
        XCTAssertEqual(controller.preview.captureID, movie.id)
        keys.registered.first?.action()
        XCTAssertNil(controller.preview.captureID, "Space again closes it")

        controller.thumbnailPreview(movie.id)
        controller.thumbnailHoverChanged(movie.id, isInside: false)
        XCTAssertNil(controller.preview.captureID, "it goes with the pointer")
        XCTAssertTrue(keys.registered.isEmpty)

        // A card that goes from under the pointer never says so.
        controller.thumbnailHoverChanged(other.id, isInside: true)
        controller.thumbnailPreview(other.id)
        controller.close(id: other.id)
        XCTAssertNil(controller.preview.captureID)
        XCTAssertTrue(keys.registered.isEmpty, "closed")
        controller.thumbnailHoverChanged(movie.id, isInside: true)
        controller.toggleVisibility()
        XCTAssertTrue(keys.registered.isEmpty, "hidden")
    }

    func testThePreviewStaysOnTheScreenBesideTheCard() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 920), card = CGRect(x: 20, y: 20, width: 240, height: 150)
        func frame(_ size: CGSize, scale: CGFloat = 2, side: OverlaySide = .left, card: CGRect = card) -> CGRect {
            OverlayLayout.previewFrame(pointSize: size, pixelSize: CGSize(width: size.width * scale, height: size.height * scale),
                                       beside: card, visibleFrame: screen, side: side)
        }
        XCTAssertEqual(frame(CGSize(width: 1000, height: 1000)), CGRect(x: 270, y: 10, width: 644, height: 644))
        XCTAssertEqual(frame(CGSize(width: 100, height: 50)).size, CGSize(width: 200, height: 100), "not past its own pixels")
        let right = CGRect(x: 1210, y: 20, width: 240, height: 150)
        XCTAssertEqual(frame(CGSize(width: 600, height: 300), scale: 1, side: .right, card: right).maxX, right.minX - OverlayLayout.spacing)
        XCTAssertTrue(screen.contains(frame(CGSize(width: 9000, height: 300))))
    }

    /// A video's card and a finished GIF's card upload as a screenshot's
    /// does: the button in the same corner, ⌘U and the menu item.
    func testARecordingsCardUploadsAsAScreenshotsDoes() throws {
        for media in [MediaType.video, .gif] {
            let hooks = FakeHooks(isCloudAvailable: true)
            let controller = makeController(hooks: hooks)
            defer { controller.closeAll() }
            let capture = try recording(media)
            controller.present(capture)
            let card = try XCTUnwrap(controller.panels[capture.id]?.thumbnail)
            card.layoutSubtreeIfNeeded()
            XCTAssertTrue(card.showsUpload, "\(media)")

            // The button, where a screenshot's card has it: the bottom-right corner.
            let upload = try XCTUnwrap(card.allButtons.first { $0.toolTip == "Upload (⌘U)" }, "\(media)")
            XCTAssertEqual(upload.accessibilityLabel(), "Upload")
            let frame = upload.convert(upload.bounds, to: card)
            XCTAssertEqual(card.bounds.maxX - frame.maxX, ThumbnailView.cornerInset, accuracy: 0.5, "\(media)")
            XCTAssertEqual(frame.minY, ThumbnailView.cornerInset, accuracy: 0.5, "\(media): at the bottom (the card is y-up)")
            upload.performClick(nil)
            XCTAssertEqual(hooks.uploads, 1, "\(media): the button")

            XCTAssertTrue(card.performKeyEquivalent(with: keyEvent("u", .command)), "\(media)")
            XCTAssertEqual(hooks.uploads, 2, "\(media): ⌘U")

            let item = try XCTUnwrap(controller.thumbnailMenu(capture.id).items.first { $0.title == "Upload" }, "\(media)")
            _ = (item.target as AnyObject?)?.perform(item.action, with: item)
            XCTAssertEqual(hooks.uploads, 3, "\(media): the menu")
        }
        let hooks = FakeHooks(isCloudAvailable: true)
        let controller = makeController(hooks: hooks)
        defer { controller.closeAll() }
        let movie = try recording(), gif = try recording(.gif)
        controller.present(movie)
        controller.present(gif)
        XCTAssertEqual(controller.thumbnailMenu(movie.id).items.map(\.title),
                       ["Copy", "Save", "Save As…", "Save All", "", "Trim…", "Upload", "", "Delete", "Close", "Close All"])
        XCTAssertEqual(controller.thumbnailMenu(gif.id).items.map(\.title),
                       ["Copy", "Save", "Save As…", "Save All", "", "Upload", "", "Delete", "Close", "Close All"])
    }

    /// While its GIF is being made a card has none of the three, and has
    /// them once the GIF is there.
    func testAGifBeingMadeCannotBeUploadedFromItsCard() throws {
        let hooks = FakeHooks(isCloudAvailable: true)
        let controller = makeController(hooks: hooks)
        defer { controller.closeAll() }
        // The card comes up with the movie, and becomes the GIF's once it is made.
        let movie = try recording()
        controller.present(movie)
        controller.setStatus(.making(0.3), for: movie.id)
        let card = try XCTUnwrap(controller.panels[movie.id]?.thumbnail)
        card.layoutSubtreeIfNeeded()
        XCTAssertFalse(card.allButtons.contains { $0.toolTip == "Upload (⌘U)" })
        card.showHoverForSnapshot(true)
        let corner = CGPoint(x: card.bounds.maxX - ThumbnailView.cornerInset - ThumbnailView.cornerButtonSize / 2,
                             y: ThumbnailView.cornerInset + ThumbnailView.cornerButtonSize / 2)
        XCTAssertFalse(card.hitTest(corner) is NSButton, "no button in its corner")
        XCTAssertFalse(card.performKeyEquivalent(with: keyEvent("u", .command)))
        XCTAssertFalse(controller.thumbnailMenu(movie.id).items.contains { $0.title == "Upload" })
        XCTAssertEqual(hooks.uploads, 0)

        let gif = try recording(.gif)
        controller.update(Capture(id: movie.id, fileURL: gif.fileURL, pixelSize: gif.pixelSize, scale: gif.scale, kind: .recording,
                                  screenRect: nil, displayID: 1, createdAt: gif.createdAt, savedURL: nil, media: .gif, duration: gif.duration))
        controller.setStatus(.idle, for: movie.id)
        XCTAssertTrue(card.allButtons.contains { $0.toolTip == "Upload (⌘U)" }, "the GIF is there")
        XCTAssertTrue(card.performKeyEquivalent(with: keyEvent("u", .command)))
        XCTAssertEqual(hooks.uploads, 1)
    }

    func testARecordingsCardSaysHowLargeItsFileIs() throws {
        let controller = makeController(hooks: FakeHooks(isCloudAvailable: false))
        defer { controller.closeAll() }
        let movie = try recording(), bytes = Int64(try XCTUnwrap(movie.fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize))
        controller.present(movie)
        let card = try XCTUnwrap(controller.panels[movie.id]?.thumbnail)
        XCTAssertEqual(card.badgeSizeText, ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
        controller.setStatus(.making(0.3), for: movie.id)
        XCTAssertNil(card.badgeSizeText, "the GIF is not there yet")
    }

    func testDoubleClickOpensARecordingInItsApp() throws {
        let controller = makeController(hooks: FakeHooks(isCloudAvailable: false))
        defer { controller.closeAll() }
        var opened: [URL] = []
        controller.openFile = { opened.append($0) }
        let movie = try recording()
        controller.present(movie)
        let view = try XCTUnwrap(controller.panels[movie.id]?.thumbnail)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                     context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        view.mouseDown(with: click)
        XCTAssertEqual(opened, [movie.fileURL])
        // The saved file, once there is one: it has the readable name.
        let file = saved.appendingPathComponent("Recording.mp4")
        try Data("a movie".utf8).write(to: file)
        controller.adoptSavedLocation(of: movie.saved(at: file))
        view.mouseDown(with: click)
        XCTAssertEqual(opened, [movie.fileURL, file])
    }

    func testRecordingThumbnailShowsDurationBadge() {
        XCTAssertEqual(card(.video, duration: 65).badgeText, "1:05")
        XCTAssertEqual(card(.gif, duration: 65).badgeText, "GIF")
        XCTAssertNil(card(.image, duration: nil).badgeText)
        XCTAssertEqual(card(.video, duration: 38.6).badgeText, "39s")
        XCTAssertEqual(card(.video, duration: 0.2).badgeText, "1s", "never no time at all")
        XCTAssertNil(card(.video, duration: 3).badgeSizeText)
        XCTAssertEqual(MediaFooter(media: .video, duration: nil, fileSize: nil)?.text, "", "a camera alone")
        XCTAssertEqual([0, 59.9, 60, 3599, 3600, 3725].map(RecordingTime.text), ["0:00", "0:59", "1:00", "59:59", "1:00:00", "1:02:05"])
    }

    // MARK: Leaving the app

    func testSavingARecordingKeepsItsExtension() throws {
        settings.fileFormat = .jpeg
        let actions = makeActions()
        for (media, ext) in [(MediaType.video, "mp4"), (.gif, "gif")] {
            let capture = try recording(media, bytes: "bytes of \(ext)")
            let url = try XCTUnwrap(try actions.save(capture))
            XCTAssertEqual(url.pathExtension, ext)
            XCTAssertTrue(url.lastPathComponent.hasPrefix("Recording 2027-01-15 at "), url.lastPathComponent)
            XCTAssertTrue(url.deletingPathExtension().lastPathComponent.hasSuffix("@2x"))
            XCTAssertEqual(try Data(contentsOf: url), Data("bytes of \(ext)".utf8), "the same bytes")
            panel.url = saved.appendingPathComponent("chosen.\(ext)")
            XCTAssertEqual(try actions.saveAs(capture), panel.url)
            XCTAssertEqual((panel.suggestedNames.last as NSString?)?.pathExtension, ext)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(panel.url)), Data("bytes of \(ext)".utf8))
            XCTAssertEqual((actions.exportName(for: capture.saved(at: saved.appendingPathComponent("Mine.\(ext)"))) as NSString).pathExtension, ext)
        }
        let image = Capture(id: UUID(), fileURL: tmp, pixelSize: .zero, scale: 1, kind: .area, screenRect: nil, displayID: 1, createdAt: Date(), savedURL: nil)
        XCTAssertEqual((actions.suggestedName(for: image) as NSString).pathExtension, "jpg", "a screenshot still follows the setting")
    }

    func testDraggingARecordingOutGivesItsOwnBytes() throws {
        settings.fileFormat = .heic
        let controller = makeController(hooks: FakeHooks(isCloudAvailable: false))
        defer { controller.closeAll() }
        controller.dragCopies = DragCopyJanitor(store: store, schedule: { _, _ in })
        let movie = try recording()
        controller.present(movie)
        let url = try XCTUnwrap(controller.thumbnailDragFileURL(movie.id))
        XCTAssertEqual(url.pathExtension, "mp4")
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Recording "))
        XCTAssertEqual(try Data(contentsOf: url), Data("a movie".utf8))
    }

    func testCopyPutsTheFileOnThePasteboard() throws {
        for mode in ClipboardMode.allCases {
            settings.clipboardMode = mode
            let movie = try recording(), actions = makeActions(copies: DragCopyJanitor(store: store, schedule: { _, _ in }))
            actions.copy(movie)
            XCTAssertNil(pasteboard.data(forType: .png), "no picture")
            let url = try XCTUnwrap(pasteboard.string(forType: .fileURL).flatMap(URL.init(string:)), "a movie is its file, whatever \(mode) says")
            XCTAssertTrue(url.lastPathComponent.hasPrefix("Recording "), "pasted under a readable name")
            XCTAssertEqual(url.pathExtension, "mp4")
            XCTAssertEqual(try Data(contentsOf: url), Data("a movie".utf8))
            // A saved recording is offered as the saved file.
            let file = saved.appendingPathComponent("\(mode).mp4")
            try Data("a movie".utf8).write(to: file)
            actions.copy(movie.saved(at: file))
            XCTAssertEqual(pasteboard.string(forType: .fileURL), file.absoluteString)
        }
    }

    func testRecordingsAreNamedAsRecordings() {
        let date = Date(timeIntervalSince1970: 1_800_000_000), utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(NameTemplate.standard.name(date: date, kind: .recording, counter: 1, timeZone: utc), "Recording 2027-01-15 at 08.00.00")
        XCTAssertEqual(NameTemplate(pattern: "{kind} {counter}").name(date: date, kind: .recording, counter: 4), "Recording 4")
        XCTAssertEqual(NameTemplate(pattern: "Screenshot {counter}").name(date: date, kind: .recording, counter: 4), "Screenshot 4", "a pattern someone wrote is theirs")
        XCTAssertEqual(NameTemplate.fileName(typed: "demo.mp4"), "demo")
        XCTAssertEqual(NameTemplate.fileName(typed: "demo.gif"), "demo")
    }

    // MARK: History

    private func openHistory() -> HistoryStore {
        HistoryStore(root: tmp.appendingPathComponent("History"), retention: { .week1 }, now: { Date(timeIntervalSince1970: 1_800_000_100) })
    }

    func testHistoryRecordsRecordings() throws {
        let history = openHistory()
        let movie = try recording(), gif = try recording(.gif, duration: 2)
        history.record(movie, name: "Demo")
        history.record(gif)
        XCTAssertEqual(history.fileURL(for: movie.id).pathExtension, "mp4")
        XCTAssertEqual(history.fileURL(for: gif.id).pathExtension, "gif")
        XCTAssertEqual(try Data(contentsOf: history.fileURL(for: movie.id)), Data("a movie".utf8))

        // Read again from disk, as after a restart.
        let reopened = openHistory()
        let entry = try XCTUnwrap(reopened.entries.first { $0.id == movie.id })
        XCTAssertEqual(entry.media, .video); XCTAssertEqual(entry.duration, 65); XCTAssertEqual(entry.kind, .recording); XCTAssertEqual(entry.name, "Demo")
        for action in [HistoryAction.annotate, .pin] { XCTAssertFalse(action.isAvailable(for: entry), action.title) }
        for action in [HistoryAction.restore, .copy, .save, .delete] { XCTAssertTrue(action.isAvailable(for: entry), action.title) }

        // Restored under its own extension, with its length.
        try FileManager.default.removeItem(at: movie.fileURL)
        let restored = try reopened.capture(for: movie.id, into: store)
        XCTAssertEqual(restored.fileURL, movie.fileURL)
        XCTAssertEqual(restored.media, .video); XCTAssertEqual(restored.duration, 65)
        XCTAssertEqual(try Data(contentsOf: restored.fileURL), Data("a movie".utf8))

        reopened.remove(movie.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.fileURL(for: movie.id).path))
        XCTAssertEqual(reopened.entries.map(\.id), [gif.id])
    }

    func testAnIndexFromBeforeRecordingsStillReads() throws {
        let old = #"{"id":"8B1C7C1E-7A53-4C5E-9E0B-0B7C2C2B7F11","createdAt":0,"kind":"area","pixelSize":[20,10],"scale":2}"#
        let entry = try JSONDecoder().decode(HistoryEntry.self, from: Data(old.utf8))
        XCTAssertEqual(entry.media, .image)
        XCTAssertNil(entry.duration)
        XCTAssertTrue(HistoryAction.annotate.isAvailable(for: entry))
    }

    func testARecordingTheIndexLostIsFoundAgain() async throws {
        let id = UUID(), url = store.newFileURL(id: id, media: .video)
        try await TestMedia.writeMovie(to: url, tones: [.warm, .cool])
        var history = openHistory()
        history.record(Capture(id: id, fileURL: url, pixelSize: CGSize(width: 320, height: 180), scale: 2, kind: .recording, screenRect: nil, displayID: 1,
                               createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedURL: nil, media: .video, duration: 0.2))
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("History/index.json"))
        history = openHistory()
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.id, id); XCTAssertEqual(entry.media, .video); XCTAssertEqual(entry.kind, .recording)
        XCTAssertEqual(entry.pixelSize, CGSize(width: 320, height: 180))
    }

    // MARK: The app

    func testRecordingsAreNotTheLastScreenshot() throws {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"), captureRoot: store.root)
        let movie = try recording()
        env.recordCapture(movie)
        XCTAssertEqual(env.history.entries.map(\.id), [movie.id], "in the history")
        XCTAssertNil(env.lastScreenshot(), "Annotate and Pin Last Screenshot are for pictures")
        XCTAssertTrue(env.freshSessionCaptures().isEmpty, "and so is Add Screenshot")
        env.annotate(movie)
        XCTAssertNil(env.openEditor(for: movie.id))
        env.pin(movie)
        XCTAssertTrue(env.pins.panels.isEmpty)
    }
}
