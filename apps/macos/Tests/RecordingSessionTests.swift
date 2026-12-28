import AVFoundation
import CoreMedia
import ScreenCaptureKit
import XCTest
@testable import NotBoringScreenshot

/// Holds whoever waits at it until it is opened.
actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

final class FakeFrameSource: FrameSource {
    var onVideo: ((CMSampleBuffer) -> Void)?
    var onAudio: ((CMSampleBuffer) -> Void)?
    var onStopped: ((Error?) -> Void)?
    var onPresenterOverlay: ((Bool) -> Void)?
    var startError: Error?
    /// Runs while the source is starting.
    var whileStarting: (() async -> Void)?
    /// Runs while it is stopping.
    var whileStopping: (() async -> Void)?
    private(set) var isRunning = false, starts = 0, stops = 0

    func start() async throws {
        starts += 1
        await whileStarting?()
        if let startError { throw startError }
        isRunning = true
    }

    func stop() async {
        stops += 1
        await whileStopping?()
        isRunning = false
    }
}

final class FakeSourceMaker: FrameSourceMaking {
    var sources: [FakeFrameSource] = []
    var requests: [(RecordingTarget, RecordingOptions)] = []
    var error: Error?
    var configure: ((FakeFrameSource) -> Void)?
    /// Runs while the screen is being looked at.
    var whileMaking: (@MainActor () async -> Void)?
    var size = MovieSize(points: CGSize(width: 160, height: 90), displayScale: 2, options: RecordingOptions())

    func source(for target: RecordingTarget, options: RecordingOptions) async throws -> (FrameSource, MovieSize) {
        requests.append((target, options))
        await whileMaking?()
        if let error { throw error }
        let source = FakeFrameSource()
        configure?(source)
        sources.append(source)
        return (source, size)
    }
}

@MainActor
final class FakeRecordingWatch: RecordingWatching {
    private(set) var watched: RecordingTarget?
    private(set) var onEnd: ((RecordingEnd) -> Void)?
    func watch(_ target: RecordingTarget, onEnd: @escaping (RecordingEnd) -> Void) {
        watched = target
        self.onEnd = onEnd
    }
    func stop() {
        watched = nil
        onEnd = nil
    }
}

/// From the request to the finished capture, on a made-up source.
@MainActor
final class RecordingSessionTests: XCTestCase {
    private var tmp: URL!
    private var store: CaptureStore!
    private var clock: TestClock!
    private var maker: FakeSourceMaker!
    private var microphones: FakeMicrophones!
    private var watch: FakeRecordingWatch!
    private var ticker: FakeTicker!
    private var session: RecordingSession!
    private var finished: [Capture] = []
    /// What each of them was recorded for.
    private var purposes: [MediaType] = []
    private var notices: [String] = []
    private let target = RecordingTarget.area(rect: CGRect(x: 10, y: 20, width: 160, height: 90), displayID: 7)

    override func setUp() async throws {
        tmp = try makeTempFolder("RecordingSessionTests")
        store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        clock = TestClock()
        maker = FakeSourceMaker()
        microphones = FakeMicrophones()
        watch = FakeRecordingWatch()
        ticker = FakeTicker()
        finished = []
        purposes = []
        notices = []
        session = makeSession(store: store)
    }

    override func tearDown() async throws {
        session = nil
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeSession(store: CaptureStore) -> RecordingSession {
        let session = RecordingSession(store: store, sources: maker, microphones: microphones, watch: watch, ticker: ticker, now: { [clock] in clock!.now })
        session.onFinished = { [unowned self] in finished.append($0); purposes.append($1) }
        session.onNotice = { [unowned self] in notices.append($0) }
        return session
    }

    private var files: [String] { (try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? [] }

    /// `seconds` of pictures from the newest source.
    private func film(seconds: Double) throws {
        let source = try XCTUnwrap(maker.sources.last)
        let picture = try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm)
        for _ in 0..<Int((seconds * 10).rounded()) {
            source.onVideo?(try TestMedia.frame(picture, at: clock.now))
            clock.advance(0.1)
        }
    }

    private func untilIdle() async throws {
        for _ in 0..<3000 where session.state != .idle { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(session.state, .idle)
    }

    // MARK: The usual way

    func testStopGivesACapture() async throws {
        await session.start(target, RecordingOptions())
        XCTAssertEqual(session.state, .recording)
        XCTAssertEqual(maker.sources.first?.isRunning, true)
        XCTAssertEqual(watch.watched, target)
        try film(seconds: 1)
        await session.stop()
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(maker.sources.first?.isRunning, false)
        XCTAssertNil(watch.watched)
        let capture = try XCTUnwrap(finished.first)
        XCTAssertEqual(finished.count, 1); XCTAssertEqual(notices, [])
        XCTAssertEqual(capture.kind, .recording); XCTAssertEqual(capture.media, .video); XCTAssertEqual(purposes, [.video])
        XCTAssertEqual(capture.pixelSize, CGSize(width: 320, height: 180)); XCTAssertEqual(capture.scale, 2)
        XCTAssertEqual(try XCTUnwrap(capture.duration), 1, accuracy: 0.01)
        XCTAssertEqual(capture.screenRect, CGRect(x: 10, y: 20, width: 160, height: 90)); XCTAssertEqual(capture.displayID, 7)
        XCTAssertEqual(files, ["\(capture.id.uuidString).mp4"])
        try TestMedia.assertTone(try PosterFrame.image(for: capture.fileURL, media: .video), .warm)
        await session.stop()                                     // nothing left to stop
        XCTAssertEqual(finished.count, 1)
    }

    /// The GIF is made from it afterwards.
    func testRecordingForAGIFGivesAMovie() async throws {
        await session.start(target, RecordingOptions(fps: 15), as: .gif)
        try film(seconds: 1)
        await session.restart()
        try film(seconds: 1)
        await session.stop()
        let capture = try XCTUnwrap(finished.first)
        XCTAssertEqual(purposes, [.gif], "a restart does not forget it")
        XCTAssertEqual(capture.media, .video); XCTAssertEqual(files, ["\(capture.id.uuidString).mp4"])
        try TestMedia.assertTone(try PosterFrame.image(for: capture.fileURL, media: .video), .warm)
    }

    func testElapsedExcludesPausedTime() async throws {
        await session.start(target, RecordingOptions())
        try film(seconds: 2)
        ticker.advance()
        XCTAssertEqual(session.elapsed, 2, accuracy: 0.001)
        session.togglePause()
        XCTAssertEqual(session.state, .paused)
        clock.advance(60)
        ticker.advance()
        XCTAssertEqual(session.elapsed, 2, accuracy: 0.001)
        session.togglePause()
        XCTAssertEqual(session.state, .recording)
        try film(seconds: 1)
        ticker.advance()
        XCTAssertEqual(session.elapsed, 3, accuracy: 0.001)
        await session.stop()
        XCTAssertEqual(try XCTUnwrap(finished.first?.duration), 3, accuracy: 0.01)
        session.togglePause()
        XCTAssertEqual(session.state, .idle, "nothing to pause")
        XCTAssertFalse(ticker.isRunning)
    }

    func testStartWhileRecordingStopsInstead() async throws {
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        await session.start(.display(3), RecordingOptions())
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(maker.sources.count, 1, "no second recording")
    }

    func testStopWhileStartingStillEndsIt() async throws {
        maker.configure = { [unowned self] source in
            source.whileStarting = {
                // Stop comes before the source runs, and waits for it.
                Task { @MainActor in await self.session.stop() }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        await session.start(target, RecordingOptions())
        try await untilIdle()
        XCTAssertEqual(maker.sources.first?.isRunning, false)
        XCTAssertEqual(files, [], "no picture was taken, so there is no movie")
        XCTAssertEqual(finished.count, 0)
    }

    func testDiscardLeavesNoFile() async throws {
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        XCTAssertEqual(files.count, 1)
        await session.discard()
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(files, [])
        XCTAssertEqual(finished, []); XCTAssertEqual(notices, [])
        XCTAssertEqual(maker.sources.first?.isRunning, false)
        XCTAssertEqual(session.elapsed, 0)
    }

    func testRestartDiscardsTheFirstFile() async throws {
        var states: [RecordingState] = []
        let options = RecordingOptions(fps: 24, maxHeight: 720)
        await session.start(target, options)
        try film(seconds: 2)
        let first = files
        let observation = session.$state.dropFirst().sink { states.append($0) }
        await session.restart()
        observation.cancel()
        XCTAssertEqual(session.state, .recording)
        XCTAssertFalse(states.contains(.idle), "the controls stay up")
        XCTAssertEqual(maker.requests.map(\.0), [target, target]); XCTAssertEqual(maker.requests.map(\.1), [options, options])
        XCTAssertEqual(files.count, 1); XCTAssertNotEqual(files, first)
        try film(seconds: 1)
        await session.stop()
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(try XCTUnwrap(finished.first?.duration), 1, accuracy: 0.01)
    }

    func testRestartWhilePausedRecords() async throws {
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        session.togglePause()
        await session.restart()
        XCTAssertEqual(session.state, .recording)
        await session.discard()
    }

    // MARK: Ends that come during a restart

    /// Records a second, asks for a restart and, while the first source is
    /// still stopping, calls `end`; then lets it stop.
    private func restart(andMeanwhile end: @escaping @MainActor (FakeFrameSource) async -> Void) async throws {
        let gate = Gate()
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        XCTAssertEqual(files.count, 1)
        let first = try XCTUnwrap(maker.sources.last)
        first.whileStopping = { await gate.wait() }
        let restarting = Task { await session.restart() }
        for _ in 0..<1000 where first.stops == 0 { await Task.yield() }
        XCTAssertEqual(first.stops, 1); XCTAssertEqual(session.state, .starting)
        let ending = Task { await end(first) }
        for _ in 0..<20 { await Task.yield() }
        await gate.open()
        await restarting.value
        await ending.value
    }

    private func assertNothingGoesOn(file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 where session.state != .idle { try await Task.sleep(for: .milliseconds(1)) }
        // Nor does anything begin a moment later.
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(session.state, .idle, file: file, line: line)
        XCTAssertFalse(maker.sources.contains { $0.isRunning }, "a source is running", file: file, line: line)
        XCTAssertFalse(ticker.isRunning, "the clock is running", file: file, line: line)
        XCTAssertNil(watch.watched, file: file, line: line)
        XCTAssertEqual(files, [], "neither what was thrown away nor a movie of nothing", file: file, line: line)
        await session.discard()
    }

    func testStopDuringARestartEndsTheNewRecording() async throws {
        try await restart { _ in await self.session.stop() }
        try await assertNothingGoesOn()
        XCTAssertEqual(finished.count, 0)
        XCTAssertEqual(notices.count, 1, "as when it is stopped before the first picture")
    }

    func testDiscardDuringARestartEndsTheNewRecording() async throws {
        try await restart { _ in await self.session.discard() }
        try await assertNothingGoesOn()
        XCTAssertEqual(finished.count, 0); XCTAssertEqual(notices, [])
    }

    func testTheSystemsStopDuringARestartEndsTheNewRecording() async throws {
        // It names the stream that was there when it was chosen.
        try await restart { first in first.onStopped?(nil) }
        try await assertNothingGoesOn()
        // Or the new one, before that has begun.
        maker.configure = { source in source.whileStarting = { source.onStopped?(nil) } }
        await session.start(target, RecordingOptions())
        try await assertNothingGoesOn()
    }

    func testTheOldStreamsErrorDoesNotEndTheNewRecording() async throws {
        try await restart { first in first.onStopped?(CaptureError.failed("gone")) }
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(maker.sources.map(\.isRunning), [false, true])
        XCTAssertEqual(notices, [])
        await session.discard()
    }

    func testTheMacSleepingDuringARestartEndsTheNewRecording() async throws {
        try await restart { _ in self.watch.onEnd?(.sleep) }
        try await assertNothingGoesOn()
    }

    func testARestartThatCannotStartLeavesNothing() async throws {
        maker.configure = { [unowned self] in if maker.sources.count == 1 { $0.startError = CaptureError.failed("no stream") } }
        try await restart { _ in await self.session.stop() }
        try await assertNothingGoesOn()
        XCTAssertEqual(notices.count, 1)
    }

    // MARK: Other ends

    func testSourceErrorFinalisesAndReports() async throws {
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        let source = try XCTUnwrap(maker.sources.first)
        let error = NSError(domain: SCStreamErrorDomain, code: -3821, userInfo: [NSLocalizedDescriptionKey: "The stream was stopped"])
        source.onStopped?(error)
        source.onStopped?(error)                                 // told twice, reported once
        try await untilIdle()
        let capture = try XCTUnwrap(finished.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.fileURL.path))
        XCTAssertEqual(try XCTUnwrap(capture.duration), 1, accuracy: 0.01)
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(notices.count, 1)
        XCTAssertTrue(notices.first?.contains("The stream was stopped") ?? false, notices.first ?? "")
    }

    func testTheRecordingIsKeptWhateverEndsIt() async throws {
        for end in [RecordingEnd.displayGone, .windowClosed, .sleep] {
            finished = []; notices = []
            await session.start(target, RecordingOptions())
            try film(seconds: 1)
            watch.onEnd?(end)
            try await untilIdle()
            XCTAssertEqual(finished.count, 1, "\(end)")
            XCTAssertEqual(notices.count, 1, "\(end) is explained")
        }
    }

    func testTheSystemsOwnStopNeedsNoExplaining() async throws {
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        maker.sources.first?.onStopped?(nil)
        try await untilIdle()
        XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(notices, [])
    }

    func testWriterFailureCleansUpAndReturnsToIdle() async throws {
        // Nothing can be written there from the start.
        store = CaptureStore(root: URL(fileURLWithPath: "/nonexistent/nbs", isDirectory: true))
        session = makeSession(store: store)
        await session.start(target, RecordingOptions())
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(notices.count, 1); XCTAssertEqual(finished, [])
        XCTAssertNotEqual(maker.sources.first?.isRunning, true)

        // It fails in the middle.
        notices = []
        store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        session = makeSession(store: store)
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        XCTAssertEqual(files.count, 1)
        session.writer?.fail(CocoaError(.fileWriteOutOfSpace))
        session.writer?.fail(CocoaError(.fileWriteOutOfSpace))
        try await untilIdle()
        XCTAssertEqual(files, [], "no broken movie is left")
        XCTAssertEqual(notices.count, 1, "told once"); XCTAssertEqual(finished, [])
        XCTAssertEqual(maker.sources.last?.isRunning, false)
        XCTAssertFalse(ticker.isRunning)
    }

    func testASourceThatCannotStartIsReported() async throws {
        maker.error = CaptureError.windowNotFound
        await session.start(target, RecordingOptions())
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(notices.count, 1); XCTAssertEqual(files, [])
        maker.error = nil
        maker.configure = { $0.startError = CaptureError.failed("no stream") }
        await session.start(target, RecordingOptions())
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(notices.count, 2); XCTAssertEqual(files, [])
        maker.configure = nil
        await session.start(target, RecordingOptions())
        XCTAssertEqual(session.state, .recording, "and the next one is not held up")
        await session.discard()
    }

    // MARK: Sound

    /// Pictures, and a steady tone from the microphone and the computer.
    private func filmWithSound(seconds: Double) async throws {
        let source = try XCTUnwrap(maker.sources.last)
        let picture = try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm)
        let wave = (0..<4800).map { 0.5 * sinf(Float($0) * 2 * .pi * 500 / 48000) }
        for _ in 0..<Int((seconds * 10).rounded()) {
            for _ in 0..<2000 where session.writer?.isReady == false { try await Task.sleep(for: .milliseconds(1)) }
            source.onVideo?(try TestMedia.frame(picture, at: clock.now))
            source.onAudio?(try TestMedia.sound(at: clock.now, channels: [wave, wave]))
            microphones.opened.last?.onAudio(try TestMedia.sound(at: clock.now, channels: [wave]))
            clock.advance(0.1)
        }
    }

    /// How long each of a movie's sounds is, in seconds.
    private func sounds(of capture: Capture?) async throws -> [Double] {
        try await TestMedia.sound(of: XCTUnwrap(capture).fileURL).map { Double($0.first?.count ?? 0) / 48000 }
    }

    func testComputerAudioConfiguresTheStream() {
        let options = RecordingOptions(recordsComputerAudio: true)
        let size = MovieSize(points: CGSize(width: 100, height: 100), displayScale: 1, options: options)
        let heard = StreamSource.configuration(for: size, origin: nil, options: options)
        XCTAssertTrue(heard.capturesAudio)
        XCTAssertTrue(heard.excludesCurrentProcessAudio, "not the app's own shutter sound")
        XCTAssertEqual(heard.sampleRate, 48000); XCTAssertEqual(heard.channelCount, 2)
        let silent = StreamSource.configuration(for: size, origin: nil, options: RecordingOptions(recordsMicrophone: true))
        XCTAssertFalse(silent.capturesAudio, "the microphone comes another way")
    }

    func testEachSoundIsRecordedOnlyWhenAsked() async throws {
        for (options, count) in [(RecordingOptions(), 0), (RecordingOptions(recordsComputerAudio: true), 1),
                                 (RecordingOptions(recordsMicrophone: true, microphoneID: "usb"), 1),
                                 (RecordingOptions(recordsComputerAudio: true, recordsMicrophone: true), 2)] {
            let before = microphones.opened.count
            await session.start(target, options)
            XCTAssertEqual(microphones.opened.count - before, options.recordsMicrophone ? 1 : 0)
            if options.recordsMicrophone { XCTAssertEqual(microphones.opened.last?.deviceID, options.microphoneID) }
            try await filmWithSound(seconds: 1)
            await session.stop()
            let found = try await sounds(of: finished.last)
            XCTAssertEqual(found.count, count)
            for length in found { XCTAssertEqual(length, 1, accuracy: 0.05) }
            XCTAssertFalse(microphones.opened.contains { $0.isRunning })
        }
        XCTAssertEqual(finished.count, 4); XCTAssertEqual(notices, [])
    }

    func testTheMicrophoneStopsHoweverTheRecordingEnds() async throws {
        let options = RecordingOptions(recordsMicrophone: true)
        await session.start(target, options)
        XCTAssertEqual(microphones.opened.map(\.isRunning), [true])
        await session.restart()
        XCTAssertEqual(microphones.opened.map(\.isRunning), [false, true])
        await session.discard()
        XCTAssertEqual(microphones.opened.map(\.isRunning), [false, false])
        maker.configure = { $0.startError = CaptureError.failed("no stream") }
        await session.start(target, options)
        XCTAssertEqual(microphones.opened.count, 3); XCTAssertEqual(microphones.opened.last?.isRunning, false, "nor when nothing starts")
    }

    func testDeviceRemovalEndsTheTrackOnly() async throws {
        await session.start(target, RecordingOptions(recordsComputerAudio: true, recordsMicrophone: true))
        try await filmWithSound(seconds: 1)
        let microphone = try XCTUnwrap(microphones.opened.first)
        microphone.onLost()
        microphone.onLost()                                      // told twice, reported once
        for _ in 0..<1000 where microphone.isRunning { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertFalse(microphone.isRunning)
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(notices.count, 1)
        try await filmWithSound(seconds: 1)
        ticker.advance()
        await session.stop()
        XCTAssertEqual(notices.count, 1); XCTAssertEqual(finished.count, 1)
        XCTAssertEqual(try XCTUnwrap(finished.first?.duration), 2, accuracy: 0.01)
        let found = try await sounds(of: finished.first)
        XCTAssertEqual(found.count, 2)
        guard found.count == 2 else { return }
        XCTAssertEqual(found[0], 1, accuracy: 0.05); XCTAssertEqual(found[1], 2, accuracy: 0.05)
    }

    func testARecordingGoesOnWithoutAMicrophoneThatCannotStart() async throws {
        microphones.startError = CaptureError.failed("It is in use.")
        await session.start(target, RecordingOptions(recordsComputerAudio: true, recordsMicrophone: true))
        XCTAssertEqual(session.state, .recording)
        XCTAssertEqual(notices.count, 1); XCTAssertTrue(notices.first?.contains("It is in use.") ?? false, "\(notices)")
        try await filmWithSound(seconds: 1)
        await session.stop()
        let found = try await sounds(of: finished.first)
        XCTAssertEqual(found.count, 1, "the computer's alone")
    }

    // MARK: Size and stream

    func testOutputSizeHonoursScaleAndMaxHeight() {
        func size(_ width: CGFloat, _ height: CGFloat, _ scale: CGFloat, _ options: RecordingOptions = RecordingOptions()) -> [Int] {
            let size = MovieSize(points: CGSize(width: width, height: height), displayScale: scale, options: options)
            return [size.width, size.height]
        }
        XCTAssertEqual(size(1512, 982, 2), [3024, 1964])
        XCTAssertEqual(size(1512, 982, 2, RecordingOptions(scaleTo1x: true)), [1512, 982])
        XCTAssertEqual(size(1512, 982, 2, RecordingOptions(maxHeight: 720)), [1108, 720])
        XCTAssertEqual(size(640, 360, 1, RecordingOptions(maxHeight: 720)), [640, 360], "never made larger")
        XCTAssertEqual(size(640, 360, 1, RecordingOptions(scaleTo1x: true)), [640, 360])
        // As large as the encoder keeps up with.
        XCTAssertEqual(size(3008, 1692, 2), [4096, 2304])
        XCTAssertEqual(size(1692, 3008, 2), [2304, 4096])
        XCTAssertEqual(size(1, 1, 1), [2, 2], "never nothing")
    }

    func testOddSizesAreRoundedToEven() {
        let size = MovieSize(points: CGSize(width: 150.5, height: 100.5), displayScale: 2, options: RecordingOptions())
        XCTAssertEqual([size.width, size.height], [300, 200])
        XCTAssertEqual(size.points, CGSize(width: 150, height: 100), "trimmed, so that no pixel is blurred")
        XCTAssertEqual(size.scale, 2)
        let plain = MovieSize(points: CGSize(width: 301, height: 201), displayScale: 1, options: RecordingOptions())
        XCTAssertEqual([plain.width, plain.height], [300, 200]); XCTAssertEqual(plain.points, CGSize(width: 300, height: 200))
        XCTAssertEqual(MovieSize(points: CGSize(width: 200, height: 100), displayScale: 2, options: RecordingOptions(scaleTo1x: true)).scale, 1)
    }

    func testStreamConfiguration() {
        let options = RecordingOptions(fps: 30, showsCursor: false)
        let size = MovieSize(points: CGSize(width: 151, height: 100), displayScale: 2, options: options)
        let area = StreamSource.configuration(for: size, origin: CGPoint(x: 5, y: 6), options: options)
        XCTAssertEqual([area.width, area.height], [302, 200])
        XCTAssertEqual(area.sourceRect, CGRect(x: 5, y: 6, width: 151, height: 100))
        XCTAssertEqual(area.minimumFrameInterval, CMTime(value: 1, timescale: 30))
        XCTAssertEqual(area.pixelFormat, kCVPixelFormatType_32BGRA)
        XCTAssertEqual(area.colorSpaceName, CGColorSpace.sRGB)
        XCTAssertEqual(area.queueDepth, 5)
        XCTAssertFalse(area.showsCursor); XCTAssertFalse(area.capturesAudio)
        XCTAssertTrue(StreamSource.configuration(for: size, origin: nil, options: RecordingOptions()).showsCursor)
    }

    func testARecordingLeavesOutTheAppAndTheDesktopIcons() {
        let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
        let windows = [
            ListedWindow(id: 1, owner: "me", layer: 25), ListedWindow(id: 2, owner: "me", layer: 0), ListedWindow(id: 3, owner: "com.apple.finder", layer: icons),
            ListedWindow(id: 4, owner: "com.apple.finder", layer: 0), ListedWindow(id: 5, owner: "other", layer: 0),
        ]
        let hiding = CaptureExclusions(recording: windows, ownApp: "me", keptOwn: [2], hidesDesktopIcons: true)
        XCTAssertEqual(hiding.apps, ["me"], "a Finder window opened later is recorded")
        XCTAssertEqual(hiding.remaining(of: windows).map(\.id), [2, 4, 5])
        // The app's windows that open meanwhile are left out as well.
        XCTAssertEqual(hiding.remaining(of: [ListedWindow(id: 9, owner: "me", layer: 3)]), [])
        let showing = CaptureExclusions(recording: windows, ownApp: "me", keptOwn: [2], hidesDesktopIcons: false)
        XCTAssertEqual(showing.remaining(of: windows).map(\.id), [2, 3, 4, 5])
    }

    // MARK: Quitting

    func testQuittingWaitsForTheMovie() async throws {
        let suite = "RecordingSessionTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let folder = tmp.appendingPathComponent("Saved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        settings.saveFolder = folder
        let env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"), captureRoot: store.root)
        XCTAssertEqual(env.shouldTerminate(reply: { XCTFail("nothing to wait for") }), .terminateNow)

        env.recorder = session
        let done = expectation(description: "reply")
        await session.start(target, RecordingOptions())
        try film(seconds: 1)
        XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(session.state, .idle)
        // Nobody sees a thumbnail any more, so the file goes where files are saved.
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(saved.count, 1); XCTAssertTrue(saved[0].hasSuffix(".mp4"), saved[0])
        XCTAssertEqual(env.history.entries.count, 1)
        XCTAssertEqual(env.history.entries.first?.savedURL?.lastPathComponent, saved[0])
    }

    func testQuittingDuringARestartWaitsUntilNothingIsRecorded() async throws {
        let suite = "RecordingSessionTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        settings.saveFolder = tmp
        let env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"), captureRoot: store.root)
        env.recorder = session
        let done = expectation(description: "reply")
        var atReply: (state: RecordingState, isRunning: Bool)?
        try await restart { [unowned self] _ in
            let answer = env.shouldTerminate {
                atReply = (self.session.state, self.maker.sources.contains { $0.isRunning })
                done.fulfill()
            }
            XCTAssertEqual(answer, .terminateLater)
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(atReply?.state, .idle); XCTAssertEqual(atReply?.isRunning, false)
        try await assertNothingGoesOn()
    }

    func testQuittingDoesNotWaitForEver() async throws {
        let suite = "RecordingSessionTests.\(UUID().uuidString)"
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"), captureRoot: store.root)
        maker.configure = { $0.whileStarting = { try? await Task.sleep(for: .milliseconds(400)) } }
        env.recorder = session
        env.quitLimit = .milliseconds(50)
        Task { await session.start(target, RecordingOptions()) }
        for _ in 0..<100 where session.state == .idle { try await Task.sleep(for: .milliseconds(1)) }
        let done = expectation(description: "reply")
        XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
        await fulfillment(of: [done], timeout: 0.35)
        try await untilIdle()
    }
}

/// Displays, windows and sleep, from notifications of the test's own.
@MainActor
final class RecordingWatchTests: XCTestCase {
    func testItNoticesWhatEndsARecording() {
        let screens = NotificationCenter(), workspace = NotificationCenter(), ticker = FakeTicker(), displays = FakeDisplays()
        var open: Set<CGWindowID> = [5]
        let watch = RecordingWatch(displays: displays, windowExists: { open.contains($0) }, screens: screens, workspace: workspace, ticker: ticker)
        var ends: [RecordingEnd] = []
        watch.watch(.display(1)) { ends.append($0) }
        screens.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(ends, [], "it is still there")
        XCTAssertFalse(ticker.isRunning, "no window to look for")
        displays.connected = [:]
        screens.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(ends, [.displayGone])
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(ends, [.displayGone, .sleep])

        ends = []
        watch.watch(.window(WindowInfo(id: 5, frame: .zero, appName: "", title: ""))) { ends.append($0) }
        ticker.advance()
        XCTAssertEqual(ends, [])
        open = []
        ticker.advance()
        XCTAssertEqual(ends, [.windowClosed])
        watch.stop()
        XCTAssertFalse(ticker.isRunning)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        XCTAssertEqual(ends, [.windowClosed], "nothing is heard after it")
    }

    func testAWindowsFrameIsInAppKitPoints() {
        func listed(onScreen: Bool) -> [[String: Any]] {
            var window: [String: Any] = [kCGWindowNumber as String: 5, kCGWindowBounds as String: ["X": 100, "Y": 50, "Width": 400, "Height": 300]]
            if onScreen { window[kCGWindowIsOnscreen as String] = true }
            return [window]
        }
        XCTAssertEqual(RecordingWatch.frame(in: listed(onScreen: true), primaryScreenHeight: 900), CGRect(x: 100, y: 550, width: 400, height: 300))
        XCTAssertNil(RecordingWatch.frame(in: listed(onScreen: false), primaryScreenHeight: 900), "minimised, hidden or in another space")
        XCTAssertNil(RecordingWatch.frame(in: [], primaryScreenHeight: 900), "closed")
    }
}
