import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The Recording column of Settings › General › After capture.
@MainActor
final class AfterRecordingTests: InAppRecordingCase {
    private var copied: String? { pasteboard.string(forType: .fileURL).flatMap(URL.init(string:))?.pathExtension }
    /// Uploads are on here, to a destination that never leaves the test.
    private var drive: FakeDestination!
    override var uploadDestinations: UploadDestinations? { UploadDestinations(googleDrive: drive, notBoringCloud: drive) }

    override func setUp() async throws {
        drive = FakeDestination()
        try await super.setUp()
    }

    override func tearDown() async throws {
        drive.readiness.open()
        drive.finish.open()
        await env.uploads?.settled()
        try await super.tearDown()
    }

    func testTheTableHasAColumnForEach() {
        XCTAssertEqual(AfterCaptureAction.allCases.filter { $0.recordingSetting != nil }, [.showOverlay, .copy, .save, .upload, .openVideoEditor])
        XCTAssertFalse(settings.uploadAfterRecording, "off until asked for")
        XCTAssertTrue(settings.showOverlayAfterRecording); XCTAssertFalse(settings.copyAfterRecording); XCTAssertFalse(settings.saveAfterRecording)
        settings.showOverlayAfterRecording = false; settings.copyAfterRecording = true; settings.saveAfterRecording = true
        let again = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertFalse(again.showOverlayAfterRecording); XCTAssertTrue(again.copyAfterRecording); XCTAssertTrue(again.saveAfterRecording)
        XCTAssertTrue(again.showOverlayAfterCapture); XCTAssertFalse(again.copyAfterCapture); XCTAssertFalse(again.saveAfterCapture)
    }

    func testAfterRecordingActionsAreSeparateFromScreenshots() async throws {
        settings.saveAfterCapture = true; settings.copyAfterCapture = true; settings.showOverlayAfterCapture = false
        settings.annotateAfterCapture = true; settings.pinAfterCapture = true
        let id = try await record(.video)
        XCTAssertEqual(saved, []); XCTAssertNil(copied)
        XCTAssertTrue(env.quickAccess.isShowing(id: id)); XCTAssertNil(env.openEditor(for: id)); XCTAssertFalse(env.pins.isPinned(id: id))
    }

    func testAVideoIsSavedCopiedAndShown() async throws {
        settings.saveAfterRecording = true; settings.copyAfterRecording = true
        let id = try await record(.video)
        XCTAssertEqual(saved, ["mp4"])
        let url = try XCTUnwrap(env.quickAccess.capture(id: id)?.savedURL, "the card knows where it is")
        XCTAssertEqual(url.deletingLastPathComponent().path, folder.path); XCTAssertEqual(env.history.entries.first?.savedURL, url)
        XCTAssertEqual(pasteboard.string(forType: .fileURL).flatMap(URL.init(string:))?.lastPathComponent, url.lastPathComponent, "the saved one")
    }

    func testWithoutTheCard() async throws {
        settings.showOverlayAfterRecording = false
        let id = try await record(.video)
        XCTAssertFalse(env.quickAccess.contains(id: id)); XCTAssertEqual(env.history.entries.map(\.id), [id])
        // A GIF is made all the same.
        let gif = try await record()
        XCTAssertFalse(env.quickAccess.contains(id: gif))
        await made(gif)
        XCTAssertFalse(env.quickAccess.contains(id: gif)); XCTAssertEqual(env.history.entries.first { $0.id == gif }?.media, .gif)
    }

    /// With no card to show it, a notice tells where the recording went.
    func testWithoutTheCardANoticeTellsWhereItWent() async throws {
        settings.saveAfterRecording = true; settings.copyAfterRecording = true
        _ = try await record(.video)
        XCTAssertNil(env.notices.panel, "the card shows it")
        settings.showOverlayAfterRecording = false
        _ = try await record(.video)
        XCTAssertEqual(env.notices.panel?.title, "Saved and copied")
        XCTAssertEqual(env.notices.panel?.preview.hasSuffix(".mp4"), true)
    }

    /// Nothing else would have it: no card, no file, no history.
    func testARecordingIsNeverLost() async throws {
        settings.showOverlayAfterRecording = false; settings.historyRetention = .never
        try await film(.video)
        XCTAssertEqual(env.quickAccess.panels.count, 1); XCTAssertEqual(env.history.entries.count, 0)
        settings.saveAfterRecording = true
        try await film(.video)
        XCTAssertEqual(env.quickAccess.panels.count, 1); XCTAssertEqual(saved, ["mp4"])
        settings.saveAfterRecording = false
        try await film(.gif)
        XCTAssertEqual(env.quickAccess.panels.count, 1)
        await encoder.completeAll(); await env.gifs.finish()
        XCTAssertEqual(env.quickAccess.panels.values.map(\.thumbnail.badgeText).filter { $0 == "GIF" }, ["GIF"])
    }

    /// The clipboard's copy goes with the next thing copied.
    func testOneThatIsOnlyCopiedIsShown() async throws {
        settings.showOverlayAfterRecording = false; settings.historyRetention = .never; settings.copyAfterRecording = true
        try await film(.video)
        XCTAssertEqual(copied, "mp4"); XCTAssertEqual(env.quickAccess.panels.count, 1)
    }

    /// It is the GIF that is saved and copied, not the movie it is made from.
    func testAGIFIsSavedAndCopiedOnceItIsMade() async throws {
        settings.saveAfterRecording = true; settings.copyAfterRecording = true
        let id = try await record()
        XCTAssertTrue(try card(id).isMaking)
        XCTAssertEqual(saved, []); XCTAssertNil(copied)
        await made(id)
        XCTAssertEqual(saved, ["gif"]); XCTAssertEqual(copied, "gif")
        XCTAssertEqual(env.quickAccess.capture(id: id)?.savedURL?.pathExtension, "gif")
        XCTAssertEqual(env.history.entries.first?.savedURL?.pathExtension, "gif")
    }

    func testAGIFThatFailedIsSavedAsAVideo() async throws {
        settings.saveAfterRecording = true
        encoder.error = FakeGIFEncoder.Broken()
        let id = try await record()
        await made(id)
        XCTAssertEqual(saved, ["mp4"]); XCTAssertEqual(env.quickAccess.capture(id: id)?.savedURL?.pathExtension, "mp4")
    }

    func testACancelledGIFIsNotSaved() async throws {
        settings.saveAfterRecording = true; settings.copyAfterRecording = true
        let id = try await record()
        env.quickAccess.thumbnailCancel(id)
        await made(id)
        XCTAssertEqual(saved, []); XCTAssertNil(copied)
    }

    func testAFinishedRecordingIsUploadedWhenAsked() async throws {
        _ = try await record(.video)
        await env.uploads?.settled()
        XCTAssertEqual(drive.uploadCount, 0, "not unless asked for")

        settings.uploadAfterRecording = true; settings.saveAfterRecording = true
        let movie = try await record(.video)
        await env.uploads?.settled()
        XCTAssertEqual(drive.uploadCount, 1)
        XCTAssertEqual(drive.lastFile?.mimeType, "video/mp4")
        let savedMovie = try XCTUnwrap(env.quickAccess.capture(id: movie)?.savedURL)
        XCTAssertEqual(drive.lastFile?.url, savedMovie, "saved first, then the saved file goes up under its name")
        XCTAssertEqual(drive.lastFile?.name, savedMovie.lastPathComponent)
        XCTAssertEqual(try card(movie).statusText, "Link copied")
        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/s/one")

        // A GIF goes up once it is made, as the GIF.
        let gif = try await record()
        await env.uploads?.settled()
        XCTAssertEqual(drive.uploadCount, 1, "not while it is being made")
        await made(gif)
        await env.uploads?.settled()
        XCTAssertEqual(drive.uploadCount, 2)
        XCTAssertEqual(drive.lastFile?.mimeType, "image/gif")
        XCTAssertEqual(env.quickAccess.capture(id: gif)?.media, .gif)
    }

    func testAStoredUploadIsIgnoredWithoutACloud() {
        settings.uploadAfterRecording = true
        XCTAssertTrue(AfterCaptureAction.checkedForRecordings(in: settings, isCloudAvailable: true).contains(.upload))
        XCTAssertFalse(AfterCaptureAction.checkedForRecordings(in: settings, isCloudAvailable: false).contains(.upload))
    }

    /// Quitting saves by itself.
    func testQuittingSavesOnce() async throws {
        settings.saveAfterRecording = true; settings.copyAfterRecording = true
        for media in [MediaType.video, .gif] {
            await session.start(target, RecordingOptions(fps: 15), as: media)
            maker.sources.last?.onVideo?(try TestMedia.frame(try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm), at: clock.now))
            clock.advance(1)
            let done = expectation(description: "reply")
            XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
            if media == .gif {
                for _ in 0..<3000 where encoder.requests.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
                await encoder.completeAll()
            }
            await fulfillment(of: [done], timeout: 5)
        }
        XCTAssertEqual(saved, ["gif", "mp4"]); XCTAssertNil(copied, "it would be gone with the app")
    }
}
