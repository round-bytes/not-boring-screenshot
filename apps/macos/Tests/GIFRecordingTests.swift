import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Makes GIFs when the test says so.
@MainActor
final class FakeGIFEncoder {
    struct Broken: LocalizedError { var errorDescription: String? { "The disk is full." } }
    private(set) var requests: [(movie: URL, url: URL, options: GIFOptions)] = []
    private var steps: [@Sendable (Double) -> Void] = []
    private var gates: [Gate] = []
    private var isOpen = false
    var error: Error?

    func encode(_ movie: URL, _ url: URL, _ options: GIFOptions, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let gate = Gate()
        requests.append((movie, url, options)); steps.append(progress); gates.append(gate)
        if !isOpen { await gate.wait() }
        try Task.checkCancellation()
        if let error { throw error }
        try TestMedia.writeGIF(to: url, tones: [.cool, .warm], width: 160, height: 90)
    }

    func step(_ index: Int, _ progress: Double) { steps[index](progress) }
    func complete(_ index: Int) async { await gates[index].open() }
    /// And those that are asked for later.
    func completeAll() async {
        isOpen = true
        for gate in gates { await gate.open() }
    }

    func untilAsked(_ count: Int) async {
        for _ in 0..<1000 where requests.count < count { await Task.yield() }
        XCTAssertEqual(requests.count, count)
    }
}

/// From the finished movie to the GIF.
@MainActor
final class GIFMakerTests: XCTestCase {
    private var tmp: URL!
    private var store: CaptureStore!
    private var encoder: FakeGIFEncoder!
    private var gifs: GIFMaker!
    private var ended: [(id: UUID, result: GIFMaker.Result)] = []
    private var steps: [(id: UUID, step: Double)] = []

    override func setUp() async throws {
        tmp = try makeTempFolder("GIFMakerTests")
        store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        encoder = FakeGIFEncoder()
        (ended, steps) = ([], [])
        gifs = GIFMaker(store: store)
        gifs.encode = { [encoder] in try await encoder!.encode($0, $1, $2, $3) }
        gifs.onEnded = { [unowned self] in ended.append(($0.id, $1)) }
        gifs.onProgress = { [unowned self] in steps.append(($0, $1)) }
    }

    override func tearDown() async throws {
        await encoder.completeAll()
        await gifs.finish()
        try? FileManager.default.removeItem(at: tmp)
    }

    private func movie(_ size: CGSize = CGSize(width: 1600, height: 900)) throws -> Capture {
        let id = UUID(), url = store.newFileURL(id: id, media: .video)
        try Data("a movie".utf8).write(to: url)
        return Capture(id: id, fileURL: url, pixelSize: size, scale: 2, kind: .recording, screenRect: CGRect(x: 1, y: 2, width: 800, height: 450),
                       displayID: 7, createdAt: Date(timeIntervalSince1970: 1_800_000_000), savedURL: nil, media: .video, duration: 3)
    }

    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []).sorted() }

    func testMovieIsDeletedAfterEncoding() async throws {
        let movie = try movie(), options = GIFOptions(fps: 10, maxWidth: 800)
        gifs.make(from: movie, options)
        await encoder.untilAsked(1)
        XCTAssertTrue(gifs.isBusy)
        XCTAssertEqual(encoder.requests[0].movie, movie.fileURL); XCTAssertEqual(encoder.requests[0].options, options)
        XCTAssertEqual(files, [movie.fileURL.lastPathComponent], "not before there is a GIF")
        await encoder.complete(0)
        await gifs.finish()
        XCTAssertFalse(gifs.isBusy)
        guard case .made(let gif)? = ended.first?.result else { return XCTFail("\(ended)") }
        XCTAssertEqual(ended.count, 1); XCTAssertEqual(files, ["\(movie.id.uuidString).gif"])
        XCTAssertEqual(gif.fileURL, store.newFileURL(id: movie.id, media: .gif))
        XCTAssertEqual(gif, Capture(id: movie.id, fileURL: gif.fileURL, pixelSize: CGSize(width: 800, height: 450), scale: 1, kind: .recording,
                                    screenRect: movie.screenRect, displayID: 7, createdAt: movie.createdAt, savedURL: nil, media: .gif, duration: 3))
        XCTAssertEqual(gif.pointSize, movie.pointSize, "as large on its card")
    }

    func testOneIsMadeAtATime() async throws {
        let first = try movie(), second = try movie()
        gifs.make(from: first, GIFOptions()); gifs.make(from: second, GIFOptions())
        await encoder.untilAsked(1)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertEqual(encoder.requests.count, 1)
        await encoder.complete(0)
        await encoder.untilAsked(2)
        await encoder.complete(1)
        await gifs.finish()
        XCTAssertEqual(ended.map(\.id), [first.id, second.id])
    }

    func testProgressIsToldInWholeSteps() async throws {
        let movie = try movie()
        gifs.make(from: movie, GIFOptions())
        await encoder.untilAsked(1)
        for step in [0, 0.101, 0.102, 0.103, 0.5] { encoder.step(0, step) }
        for _ in 0..<1000 where steps.count < 3 { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(steps.map(\.step), [0, 0.1, 0.5]); XCTAssertEqual(Set(steps.map(\.id)), [movie.id])
        gifs.cancel(movie.id)
        encoder.step(0, 0.9)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(steps.count, 3, "nothing about one that has ended")
    }

    func testCancelRemovesTheMovieAndGoesOnWithTheNext() async throws {
        let first = try movie(), second = try movie(), third = try movie()
        for movie in [first, second, third] { gifs.make(from: movie, GIFOptions()) }
        await encoder.untilAsked(1)
        gifs.cancel(second.id)                                   // has not begun
        gifs.cancel(first.id)                                    // is being made
        XCTAssertEqual(ended.map(\.id), [second.id, first.id], "told at once")
        for (_, result) in ended { guard case .cancelled = result else { return XCTFail("\(result)") } }
        XCTAssertEqual(files, [third.fileURL.lastPathComponent])
        gifs.cancel(first.id); gifs.cancel(UUID())
        XCTAssertEqual(ended.count, 2)
        await encoder.complete(0)
        await encoder.untilAsked(2)
        XCTAssertEqual(encoder.requests[1].movie, third.fileURL)
        await encoder.complete(1)
        await gifs.finish()
        XCTAssertEqual(files, ["\(third.id.uuidString).gif"])
    }

    func testOneCompletedWhileItWasCancelledIsRemoved() async throws {
        gifs.encode = { [encoder] movie, url, options, progress in
            // Too late to be stopped.
            try? await encoder!.encode(movie, url, options, progress)
            try TestMedia.writeGIF(to: url, tones: [.cool])
        }
        let movie = try movie()
        gifs.make(from: movie, GIFOptions())
        await encoder.untilAsked(1)
        gifs.cancel(movie.id)
        await encoder.complete(0)
        await gifs.finish()
        XCTAssertEqual(files, []); XCTAssertEqual(ended.count, 1)
    }

    func testAFailureKeepsTheMovie() async throws {
        encoder.error = FakeGIFEncoder.Broken()
        let movie = try movie()
        gifs.make(from: movie, GIFOptions())
        await encoder.untilAsked(1)
        await encoder.complete(0)
        await gifs.finish()
        guard case .failed(let error)? = ended.first?.result else { return XCTFail("\(ended)") }
        XCTAssertEqual(error.localizedDescription, "The disk is full.")
        XCTAssertEqual(files, [movie.fileURL.lastPathComponent])
    }

    func testGivingUpHandsBackTheMovies() async throws {
        let first = try movie(), second = try movie()
        gifs.make(from: first, GIFOptions()); gifs.make(from: second, GIFOptions())
        await encoder.untilAsked(1)
        XCTAssertEqual(gifs.giveUp(), [first, second])
        XCTAssertFalse(gifs.isBusy)
        await encoder.complete(0)
        await gifs.finish()
        XCTAssertEqual(ended.count, 0); XCTAssertEqual(encoder.requests.count, 1)
        XCTAssertEqual(files, [first.fileURL.lastPathComponent, second.fileURL.lastPathComponent].sorted())
    }
}

/// A GIF on its card, in the history and at quit.
@MainActor
final class GIFRecordingTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var env: AppEnvironment!
    private var encoder: FakeGIFEncoder!
    private var session: RecordingSession!
    private var maker: FakeSourceMaker!
    private var clock: TestClock!
    private var scheduler: FakeScheduler!
    private let target = RecordingTarget.area(rect: CGRect(x: 10, y: 20, width: 160, height: 90), displayID: 7)

    override func setUp() async throws {
        tmp = try makeTempFolder("GIFRecordingTests")
        folder = tmp.appendingPathComponent("Saved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = "GIFRecordingTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake(), historyRoot: tmp.appendingPathComponent("History"),
                             captureRoot: tmp.appendingPathComponent("Captures"))
        encoder = FakeGIFEncoder(); maker = FakeSourceMaker(); clock = TestClock(); scheduler = FakeScheduler()
        env.gifs.encode = { [encoder] in try await encoder!.encode($0, $1, $2, $3) }
        env.quickAccess.schedule = { [scheduler] in scheduler!.schedule($0, $1) }
        session = RecordingSession(store: env.store, sources: maker, microphones: FakeMicrophones(), watch: FakeRecordingWatch(), ticker: FakeTicker(),
                                   now: { [clock] in clock!.now })
        env.recorder = session
    }

    override func tearDown() async throws {
        env.quickAccess.closeAll()
        await encoder.completeAll()
        await env.gifs.finish()
        await session.discard()
        env = nil; session = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// Records for a GIF, up to where it is being made.
    private func record(seconds: Double = 1) async throws -> UUID {
        let before = encoder.requests.count
        await session.start(target, RecordingOptions(fps: 15), as: .gif)
        let picture = try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm)
        for _ in 0..<Int((min(seconds, 1) * 10).rounded()) {
            maker.sources.last?.onVideo?(try TestMedia.frame(picture, at: clock.now))
            clock.advance(0.1)
        }
        clock.advance(max(seconds - 1, 0))
        await session.stop()
        if before == 0 { await encoder.untilAsked(1) }
        return try XCTUnwrap(env.history.entries.first?.id)
    }

    private func card(_ id: UUID) throws -> ThumbnailView { try XCTUnwrap(env.quickAccess.panels[id]?.thumbnail) }
    private func made(_ id: UUID) async { await encoder.completeAll(); await env.gifs.finish() }
    private var sessionFiles: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: env.store.root.path)) ?? []).sorted() }
    private var historyFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("History").path)) ?? []).filter { $0.hasPrefix("index") == false }.sorted()
    }

    func testTheCardIsThereWhileTheGIFIsBeingMade() async throws {
        settings.gifFPS = 12
        let id = try await record()
        let view = try card(id)
        XCTAssertEqual(encoder.requests[0].options, settings.gifOptions); XCTAssertEqual(encoder.requests[0].options.fps, 12)
        XCTAssertEqual(view.badgeText, "GIF"); XCTAssertTrue(view.isMaking)
        XCTAssertEqual(view.allButtons.filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap(\.toolTip), ["Cancel the GIF", "Close (⌘W)"])
        XCTAssertEqual(env.history.entries.map(\.media), [.video], "kept, should the app not live to make it")
        env.quickAccess.setStatus(.making(0.4), for: id)
        XCTAssertEqual(view.progress ?? 0, 0.4, accuracy: 0.001)

        await made(id)
        let now = try card(id)
        XCTAssertFalse(now.isMaking); XCTAssertNil(now.progress); XCTAssertEqual(now.badgeText, "GIF")
        XCTAssertEqual(now.allButtons.filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap(\.toolTip), ["Copy (⌘C)", "Save (⌘S)", "Close (⌘W)"])
        XCTAssertEqual(env.quickAccess.capture(id: id)?.media, .gif)
        XCTAssertEqual(sessionFiles, ["\(id.uuidString).gif"])
        XCTAssertEqual(env.history.entries.map(\.id), [id]); XCTAssertEqual(env.history.entries.map(\.media), [.gif])
        XCTAssertEqual(historyFiles, ["\(id.uuidString).gif"], "the movie went")
    }

    /// With the real encoder.
    func testARecordingBecomesAGIF() async throws {
        env.gifs.encode = { try await GIFEncoder.encode(movie: $0, to: $1, $2, progress: $3) }
        settings.gifFPS = 10; settings.gifSize = .w480
        await session.start(target, RecordingOptions(fps: 10), as: .gif)
        for tone in [TestMedia.Tone.warm, .cool] {
            let picture = try TestMedia.pixelBuffer(width: 320, height: 180, tone: tone)
            for _ in 0..<5 {
                maker.sources.last?.onVideo?(try TestMedia.frame(picture, at: clock.now))
                clock.advance(0.1)
            }
        }
        await session.stop()
        await env.gifs.finish()
        let id = try XCTUnwrap(env.history.entries.first?.id), gif = try XCTUnwrap(env.quickAccess.capture(id: id))
        XCTAssertEqual(gif.media, .gif); XCTAssertEqual(gif.pixelSize, CGSize(width: 320, height: 180), "never larger than the recording")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif.fileURL as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 2, "one for each picture that differs")
        let picture = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 1, nil))
        XCTAssertEqual(CGSize(width: picture.width, height: picture.height), gif.pixelSize)
        try TestMedia.assertTone(try PosterFrame.image(for: gif.fileURL, media: .gif), .warm)
        try TestMedia.assertTone(picture, .cool)
    }

    /// There is no file yet that anyone asked for.
    func testNothingCanBeDoneWithItYet() async throws {
        let id = try await record(), cards = env.quickAccess, view = try card(id)
        var opened: [URL] = []
        cards.openFile = { opened.append($0) }
        cards.thumbnailCopy(id); cards.thumbnailSave(id); cards.saveAll(); cards.thumbnailOpen(id)
        XCTAssertNil(cards.thumbnailDragFileURL(id))
        _ = view.performKeyEquivalent(with: keyEvent("c", .command))
        XCTAssertTrue(cards.isShowing(id: id)); XCTAssertEqual(opened, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        XCTAssertEqual(cards.thumbnailMenu(id).items.map(\.title), ["Cancel GIF", "", "Close", "Close All"])
        await made(id)
        XCTAssertEqual(cards.thumbnailMenu(id).items.map(\.title), ["Copy", "Save", "Save As…", "", "Delete", "Close", "Close All"])
        cards.thumbnailSave(id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { ($0 as NSString).pathExtension }, ["gif"])
    }

    func testCancelLeavesNothing() async throws {
        let id = try await record()
        env.quickAccess.thumbnailCancel(id)
        XCTAssertFalse(env.quickAccess.contains(id: id), "not even to be restored")
        XCTAssertEqual(env.history.entries.count, 0); XCTAssertEqual(historyFiles, [])
        await made(id)
        XCTAssertEqual(sessionFiles, []); XCTAssertFalse(env.quickAccess.contains(id: id)); XCTAssertEqual(env.history.entries.count, 0)
    }

    func testClosingTheCardDoesNotStopTheGIF() async throws {
        let id = try await record()
        env.quickAccess.close(id: id)
        env.quickAccess.restoreRecentlyClosed()
        XCTAssertTrue(try card(id).isMaking, "as it was")
        env.quickAccess.closeAll()
        await made(id)
        XCTAssertFalse(env.quickAccess.isShowing(id: id), "it does not come back by itself")
        XCTAssertEqual(env.history.entries.map(\.media), [.gif])
        env.quickAccess.restoreRecentlyClosed()
        XCTAssertFalse(try card(id).isMaking)
        XCTAssertEqual(env.quickAccess.capture(id: id)?.media, .gif)
    }

    func testTheCardClosesByItselfOnlyOnceItIsMade() async throws {
        settings.autoCloseEnabled = true; settings.autoCloseAction = .saveAndClose
        let id = try await record()
        scheduler.fireAll()
        XCTAssertTrue(env.quickAccess.isShowing(id: id))
        await made(id)
        XCTAssertEqual(scheduler.live.count, 1)
        scheduler.fireAll()
        XCTAssertFalse(env.quickAccess.isShowing(id: id))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { ($0 as NSString).pathExtension }, ["gif"])
    }

    func testAFailureLeavesTheVideo() async throws {
        encoder.error = FakeGIFEncoder.Broken()
        let id = try await record()
        await made(id)
        let view = try card(id)
        XCTAssertFalse(view.isMaking); XCTAssertEqual(view.badgeText, "0:01")
        XCTAssertEqual(env.quickAccess.capture(id: id)?.media, .video); XCTAssertEqual(env.history.entries.map(\.media), [.video])
        XCTAssertEqual(sessionFiles, ["\(id.uuidString).mp4"])
        XCTAssertEqual(env.notices.panel?.title, "GIF Not Made")
        XCTAssertEqual(env.notices.panel?.preview, "The recording was kept as a video. The disk is full.")
    }

    func testDeletedFromTheHistoryMeanwhileItStaysDeleted() async throws {
        let id = try await record()
        env.history.remove(id)
        await made(id)
        XCTAssertEqual(env.history.entries.count, 0)
        XCTAssertEqual(env.quickAccess.capture(id: id)?.media, .gif, "the card is another matter")
    }

    func testALongGIFSuggestsAVideo() async throws {
        _ = try await record(seconds: 60)
        XCTAssertNil(env.notices.panel)
        _ = try await record(seconds: 62)
        XCTAssertEqual(env.notices.panel?.title, "Long GIF")
        XCTAssertEqual(env.gifs.count, 2, "it is made all the same")
    }

    // MARK: Quitting

    func testQuittingWaitsForTheGIF() async throws {
        _ = try await record()
        let done = expectation(description: "reply")
        XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
        await encoder.completeAll()
        await fulfillment(of: [done], timeout: 5)
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(saved.map { ($0 as NSString).pathExtension }, ["gif"])
        XCTAssertEqual(env.history.entries.first?.savedURL?.lastPathComponent, saved.first)
        XCTAssertEqual(env.shouldTerminate(reply: { XCTFail("nothing to wait for") }), .terminateNow)
    }

    func testStoppedByQuittingItIsStillMade() async throws {
        await session.start(target, RecordingOptions(fps: 15), as: .gif)
        maker.sources.last?.onVideo?(try TestMedia.frame(try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm), at: clock.now))
        clock.advance(1)
        let done = expectation(description: "reply")
        XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
        for _ in 0..<3000 where encoder.requests.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        await encoder.completeAll()
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).map { ($0 as NSString).pathExtension }, ["gif"])
    }

    func testQuittingSavesTheMovieWhenTheGIFTakesTooLong() async throws {
        let id = try await record()
        env.quitLimit = .milliseconds(50)
        let done = expectation(description: "reply")
        XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
        await fulfillment(of: [done], timeout: 5)
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(saved.map { ($0 as NSString).pathExtension }, ["mp4"])
        XCTAssertEqual(env.history.entries.map(\.id), [id]); XCTAssertEqual(env.history.entries.first?.savedURL?.lastPathComponent, saved.first)
    }

    // MARK: Settings

    func testGIFSettings() {
        XCTAssertEqual(settings.gifOptions, GIFOptions(fps: 15, quality: 0.7, optimizes: true, maxWidth: 800))
        XCTAssertEqual(GIFSize.allCases.map(\.maxWidth), [nil, 1200, 800, 640, 480])
        settings.gifFPS = 24; settings.gifQuality = 0.2; settings.optimizeGIFs = false; settings.gifSize = .original
        let again = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(again.gifOptions, GIFOptions(fps: 24, quality: 0.2, optimizes: false, maxWidth: nil))
        UserDefaults(suiteName: suiteName)!.set(500, forKey: "gifFPS")
        UserDefaults(suiteName: suiteName)!.set(-3, forKey: "gifQuality")
        let odd = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertEqual(odd.gifFPS, 30); XCTAssertEqual(odd.gifQuality, 0)
    }
}
