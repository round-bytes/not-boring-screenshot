import CoreMedia
import ScreenCaptureKit
import XCTest
@testable import Openshot

/// From the chosen area to the stitched picture, on made-up frames.
@MainActor
final class ScrollingSessionTests: XCTestCase {
    private var sources: FakeScrollingSources!
    private var stitcher: FakeStitcher!
    private var watch: FakeRecordingWatch!
    private var clock: TestClock!
    private var session: ScrollingSession!
    private var notices: [String] = []
    private var made: [(UInt32, UInt32, UInt32)] = []
    private let rect = CGRect(x: 10, y: 20, width: 2, height: 1.5)

    override func setUp() async throws {
        sources = FakeScrollingSources()
        stitcher = FakeStitcher()
        watch = FakeRecordingWatch()
        clock = TestClock()
        notices = []
        made = []
        session = makeSession { [unowned self] in
            made.append(($0, $1, $2))
            return stitcher
        }
    }

    private func makeSession(_ stitcher: @escaping (UInt32, UInt32, UInt32) throws -> StitcherHandleProtocol) -> ScrollingSession {
        let session = ScrollingSession(sources: sources, watch: watch, makeStitcher: stitcher, now: { [clock] in clock!.now.seconds },
                                       patience: .milliseconds(50))
        session.onNotice = { [unowned self] in notices.append($0) }
        return session
    }

    /// Starts a capture and returns once its stream runs.
    private func begin(_ session: ScrollingSession? = nil) async throws -> Task<CapturedImage?, Error> {
        let session = session ?? self.session!, rect = rect
        let task = Task { try await session.capture(rect, on: 7) }
        await eventually("the capture never started") { session.state == .capturing }
        return task
    }

    private func frame(_ tone: TestMedia.Tone = .grey, width: Int = 4, height: Int = 3, status: SCFrameStatus = .complete) throws -> CMSampleBuffer {
        try TestMedia.frame(try TestMedia.pixelBuffer(width: width, height: height, tone: tone), at: .zero, status: status)
    }

    private func frame(shade: UInt8) throws -> CMSampleBuffer {
        let picture = try TestMedia.pixelBuffer(width: 4, height: 3, tone: .grey)
        CVPixelBufferLockBaseAddress(picture, [])
        memset(CVPixelBufferGetBaseAddress(picture), Int32(shade), CVPixelBufferGetDataSize(picture))
        CVPixelBufferUnlockBaseAddress(picture, [])
        return try TestMedia.frame(picture, at: .zero, status: .complete)
    }

    /// Sends a frame and waits until what came of it is known.
    private func scroll(_ times: Int = 1) async throws {
        for _ in 0..<times {
            let before = heard
            sources.frames.onVideo?(try frame())
            await eventually("nothing came of a frame") { heard > before }
        }
    }

    private var heard = 0
    private func listen() { session.onPush = { [unowned self] _ in heard += 1 } }

    // MARK: Frames

    func testFramesReachTheStitcherInOrder() async throws {
        listen()
        let capture = try await begin()
        for tone in [TestMedia.Tone.warm, .cool, .grey] {
            let before = heard
            sources.frames.onVideo?(try frame(tone))
            await eventually("a frame was lost") { heard > before }
        }
        XCTAssertEqual(stitcher.pushes.map { Array($0.prefix(4)) }, [[40, 60, 200, 255], [190, 90, 30, 255], [120, 120, 120, 255]])
        XCTAssertEqual(made.map { [$0.0, $0.1, $0.2] }, [[4, 3, 16_384]])
        session.done()
        _ = try await capture.value
    }

    /// Working through every one of them, the picture so far would fall
    /// further behind the screen with each.
    func testOfTheFramesThatWaitTheNewestGoesFirst() async throws {
        let pushes = try await pushesOfFourFrames([.first])
        XCTAssertEqual(pushes, [40, 60])
    }

    /// After a fast scroll it has nothing in common with what is held, and the
    /// ones before it lead there.
    func testTheFramesBeforeItAreNeededWhenTheNewestCannotBePlaced() async throws {
        let pushes = try await pushesOfFourFrames([.first, .lost])
        XCTAssertEqual(pushes, [40, 60, 120, 60])
        XCTAssertEqual(session.hint, .scroll)
    }

    /// Down and up again while the stitcher was busy.
    func testTheWayBackIsLookedAtAsWell() async throws {
        let pushes = try await pushesOfFourFrames([.first, .revisited])
        XCTAssertEqual(pushes, [40, 60, 190])
    }

    /// The first bytes of what reached the stitcher, when three more frames
    /// come while the first is being placed.
    private func pushesOfFourFrames(_ script: [Push]) async throws -> [UInt8] {
        stitcher = FakeStitcher(script)
        stitcher.gate = DispatchSemaphore(value: 0)
        let capture = try await begin()
        sources.frames.onVideo?(try frame(.warm))
        await eventually("no push") { stitcher.pushes.count == 1 }
        for shade in [120, 190, 60] { sources.frames.onVideo?(try frame(shade: UInt8(shade))) }
        for _ in 0..<8 { stitcher.gate?.signal() }
        session.done()
        _ = try await capture.value
        return stitcher.pushes.map { $0[0] }
    }

    /// Frames are megabytes each, so only so many wait. Past that every other
    /// one goes, the oldest and the newest stay.
    func testWaitingFramesAreThinnedOutPastTheLimit() {
        XCTAssertEqual(FramePump.thinned([1, 2, 3, 4, 5, 6], limit: 5), [1, 3, 5, 6])
        XCTAssertEqual(FramePump.thinned([1, 2, 3, 4, 5], limit: 4), [1, 3, 5])
        XCTAssertEqual(FramePump.thinned([1, 2], limit: 4), [1, 2])
        XCTAssertEqual(FramePump.limit(width: 2200, height: 1520), 30)
        XCTAssertEqual(FramePump.limit(width: 8000, height: 8000), 2)
    }

    func testIncompleteFramesAndOnesOfAnotherSizeAreSkipped() async throws {
        listen()
        let capture = try await begin()
        sources.frames.onVideo?(try frame(status: .idle))
        sources.frames.onVideo?(try frame(status: .blank))
        sources.frames.onVideo?(try frame(width: 8, height: 3))
        try await scroll()
        XCTAssertEqual(stitcher.pushes.count, 1)
        session.done()
        _ = try await capture.value
    }

    func testPackingDropsRowPadding() throws {
        var bytes: [UInt8] = []
        for row in 0..<3 { bytes += (0..<8).map { UInt8(row * 10 + $0) } + [UInt8](repeating: 99, count: 24) }
        var made: CVPixelBuffer?
        try bytes.withUnsafeMutableBytes { raw in
            CVPixelBufferCreateWithBytes(nil, 2, 3, kCVPixelFormatType_32BGRA, try XCTUnwrap(raw.baseAddress), 32, nil, nil, nil, &made)
            let packed = try XCTUnwrap(FramePump.packed(XCTUnwrap(made)))
            XCTAssertEqual([UInt8](packed), (0..<3).flatMap { row in (0..<8).map { UInt8(row * 10 + $0) } })
        }
    }

    // MARK: What is shown

    func testHintsFollowOutcomes() async throws {
        stitcher = FakeStitcher([.first, .lost, .appended(added: 5), .ambiguous, .noMotion, .lost, .revisited])
        listen()
        let capture = try await begin()
        var hints: [ScrollingHint] = []
        for _ in 0..<7 {
            try await scroll()
            hints.append(session.hint)
        }
        XCTAssertEqual(hints, [.scroll, .lost, .scroll, .uncertain, .scroll, .lost, .scroll])
        XCTAssertEqual(session.length, 5)
        session.done()
        _ = try await capture.value
    }

    /// Two seconds without a frame that could be placed.
    func testBeingStuckIsSaidUntilTheCaptureGoesOn() async throws {
        stitcher = FakeStitcher([.first, .lost, .ambiguous, .lost, .noMotion, .appended(added: 5), .lost])
        listen()
        let capture = try await begin()
        var hints: [ScrollingHint] = []
        for wait in [0, 0.5, 1.5, 0.5, 0.5, 0.5, 0.5] {
            clock.advance(wait)
            try await scroll()
            hints.append(session.hint)
        }
        XCTAssertEqual(hints, [.scroll, .lost, .uncertain, .stuck, .stuck, .scroll, .lost])
        session.done()
        _ = try await capture.value
    }

    func testFullGivesOneNoticeAndTakesNoMoreFrames() async throws {
        stitcher = FakeStitcher([.first, .full])
        listen()
        let capture = try await begin()
        try await scroll(2)
        XCTAssertEqual(session.hint, .full)
        sources.frames.onVideo?(try frame())
        sources.frames.onVideo?(try frame())
        session.done()
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(stitcher.pushes.count, 2)
        XCTAssertEqual(notices, ["This is the longest capture the app can keep. Press Done to keep it."])
    }

    /// At most twenty times a second, and the last one shows all there is.
    func testThePreviewIsMadeNowAndThenAndEndsUpToDate() async throws {
        listen()
        stitcher.direction = .vertical
        let capture = try await begin()
        try await scroll(6)
        await eventually("the preview fell behind") { (try? session.preview.map { try rawBytes(of: $0.image) }?.first) == 60 }
        XCTAssertEqual(session.preview?.axis, .vertical)
        XCTAssertEqual(stitcher.previews, 2)
        session.done()
        _ = try await capture.value
    }

    // MARK: Ending

    func testDoneDeliversOneImageAtTheSelectionsScale() async throws {
        stitcher.result = Stitched(width: 2, height: 1, rgba: Data([1, 2, 3, 255, 4, 5, 6, 255]))
        listen()
        let capture = try await begin()
        XCTAssertEqual(sources.requests.map(\.rect), [rect])
        XCTAssertEqual(sources.requests.map(\.displayID), [7])
        try await scroll()
        session.done()
        XCTAssertEqual(session.state, .finishing)
        let ended = try await capture.value
        let result = try XCTUnwrap(ended)
        XCTAssertEqual([result.image.width, result.image.height], [2, 1])
        XCTAssertEqual(try rawBytes(of: result.image), [1, 2, 3, 255, 4, 5, 6, 255])
        XCTAssertEqual(result.scale, 2)
        XCTAssertEqual(result.image.colorSpace?.name, CGColorSpace.displayP3)
        XCTAssertEqual(session.state, .idle)
        XCTAssertFalse(sources.frames.isRunning)
        XCTAssertNil(watch.watched)
        XCTAssertNil(session.preview)
        XCTAssertEqual(notices, [])
    }

    /// Whoever is quick gets the last lines as well.
    func testDoneWaitsForTheFrameThatIsWaiting() async throws {
        stitcher.gate = DispatchSemaphore(value: 0)
        let capture = try await begin()
        sources.frames.onVideo?(try frame(.warm))
        await eventually("no push") { stitcher.pushes.count == 1 }
        sources.frames.onVideo?(try frame(.cool))
        session.done()
        await eventually("the stream goes on") { !sources.frames.isRunning }
        // Long enough for the end to be reached with the frame still waiting.
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertFalse(stitcher.isFinished)
        stitcher.gate?.signal()
        stitcher.gate?.signal()
        _ = try await capture.value
        XCTAssertEqual(stitcher.pushes.map { $0[0] }, [40, 190])
        XCTAssertTrue(stitcher.isFinished)
    }

    func testDoneBeforeAnyPictureKeepsNothingAndSaysSo() async throws {
        stitcher.result = nil
        let capture = try await begin()
        session.done()
        let image = try await capture.value
        XCTAssertNil(image)
        XCTAssertEqual(notices, ["Nothing was captured. No picture of the area arrived."])
        XCTAssertEqual(session.state, .idle)
    }

    /// The first picture comes a moment after the stream starts.
    func testDoneRightAfterTheStartWaitsForThePicture() async throws {
        session = ScrollingSession(sources: sources, watch: watch, makeStitcher: { [stitcher] _, _, _ in stitcher! }, patience: .seconds(20))
        let capture = try await begin()
        session.done()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(sources.frames.isRunning)
        sources.frames.onVideo?(try frame())
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(stitcher.pushes.count, 1)
    }

    func testCancelDeliversNothingAndStopsTheStream() async throws {
        listen()
        let capture = try await begin()
        try await scroll(2)
        session.cancel()
        let image = try await capture.value
        XCTAssertNil(image)
        XCTAssertFalse(stitcher.isFinished)
        XCTAssertFalse(sources.frames.isRunning)
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(notices, [])
    }

    func testCancelWhileStartingNeverShowsAsCapturing() async throws {
        let gate = Gate()
        sources.frames.whileStarting = { await gate.wait() }
        let task = Task { try await session.capture(rect, on: 7) }
        await eventually("never asked to start") { sources.frames.starts == 1 }
        XCTAssertEqual(session.state, .starting)
        session.cancel()
        XCTAssertEqual(session.state, .finishing)
        await gate.open()
        let image = try await task.value
        XCTAssertNil(image)
        XCTAssertEqual(sources.frames.stops, 1)
        XCTAssertEqual(session.state, .idle)
    }

    func testStreamErrorFinishesWithWhatIsStitchedAndANotice() async throws {
        listen()
        let capture = try await begin()
        try await scroll()
        sources.frames.onStopped?(CaptureError.failed("The disk caught fire."))
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(notices, ["The scrolling capture ended early. The disk caught fire."])
    }

    /// In the system's own menu: as good as Done.
    func testStoppingInTheSystemsMenuKeepsTheCapture() async throws {
        listen()
        let capture = try await begin()
        try await scroll()
        sources.frames.onStopped?(nil)
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(notices, [])
    }

    func testDisplayRemovalFinishesWithANotice() async throws {
        listen()
        let capture = try await begin()
        XCTAssertEqual(watch.watched, .area(rect: rect, displayID: 7))
        try await scroll()
        watch.onEnd?(.displayGone)
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(notices, ["The scrolling capture ended because its display was disconnected."])
    }

    /// Unplugging a display also stops its stream, with an error.
    func testTwoReasonsToEndGiveOneImageAndOneNotice() async throws {
        listen()
        let capture = try await begin()
        try await scroll()
        let error = sources.frames.onStopped
        watch.onEnd?(.displayGone)
        error?(CaptureError.displayNotFound)
        session.done()
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(notices, ["The scrolling capture ended because its display was disconnected."])
    }

    /// A stitcher that broke keeps no picture. The first one is still there.
    func testABrokenStitcherLeavesTheAreaAsItWas() async throws {
        stitcher.result = nil
        listen()
        let capture = try await begin()
        sources.frames.onVideo?(try frame(.warm))
        await eventually("no push") { heard == 1 }
        stitcher.error = .Internal
        sources.frames.onVideo?(try frame(.cool))
        let ended = try await capture.value
        let image = try XCTUnwrap(ended).image
        XCTAssertEqual([image.width, image.height], [4, 3])
        XCTAssertEqual(Array(try rawBytes(of: image).prefix(3)), [40, 60, 200])
        XCTAssertEqual(notices, ["The scrolling capture failed. Only the area as it was at the start could be kept."])
    }

    // MARK: Starting

    func testASecondStartIsIgnored() async throws {
        listen()
        let capture = try await begin()
        let second = try await session.capture(rect, on: 7)
        XCTAssertNil(second)
        XCTAssertEqual(sources.requests.count, 1)
        XCTAssertEqual(session.state, .capturing)
        try await scroll()
        session.done()
        let image = try await capture.value
        XCTAssertNotNil(image)
    }

    func testAFailedStartIsThrownAndAnotherCanFollow() async throws {
        sources.error = CaptureError.permissionDenied
        do {
            _ = try await session.capture(rect, on: 7)
            XCTFail("started")
        } catch { XCTAssertEqual(error as? CaptureError, .permissionDenied) }
        XCTAssertEqual(session.state, .idle)
        sources.error = nil
        sources.frames.startError = CaptureError.failed("No stream")
        do {
            _ = try await session.capture(rect, on: 7)
            XCTFail("started")
        } catch { XCTAssertEqual(error as? CaptureError, .failed("No stream")) }
        XCTAssertEqual(session.state, .idle)
        XCTAssertNil(watch.watched)
        sources.frames.startError = nil
        let capture = try await begin()
        session.cancel()
        _ = try await capture.value
    }

    /// Before its stream was started.
    func testAnAreaTooLargeToStitchIsRefused() async throws {
        sources.width = 20_000
        session = makeSession { try StitcherHandle(width: $0, height: $1, maxLength: $2) }
        do {
            _ = try await session.capture(rect, on: 7)
            XCTFail("started")
        } catch { XCTAssertEqual(error as? CaptureError, .failed("The area is too large for a scrolling capture.")) }
        XCTAssertEqual(sources.frames.starts, 0)
        XCTAssertEqual(session.state, .idle)
    }

    /// What an earlier capture still had to say is not taken for this one's.
    func testNothingIsLeftOfTheCaptureBefore() async throws {
        listen()
        var capture = try await begin()
        try await scroll(3)
        let late = sources.frames.onStopped
        session.cancel()
        _ = try await capture.value
        sources.frames = FakeFrameSource()
        stitcher = FakeStitcher([.first])
        capture = try await begin()
        XCTAssertEqual(session.length, 0)
        XCTAssertNil(session.preview)
        late?(CaptureError.failed("Old news"))
        try await scroll()
        XCTAssertEqual(session.state, .capturing)
        session.done()
        let image = try await capture.value
        XCTAssertNotNil(image)
        XCTAssertEqual(notices, [])
    }

    // MARK: With the real stitcher

    private func captureOfPage(_ page: TestPage, at heights: [Int], rows: Int) async throws -> CGImage {
        (sources.width, sources.height) = (page.width, rows)
        session = makeSession { try StitcherHandle(width: $0, height: $1, maxLength: $2) }
        listen()
        let capture = try await begin()
        for y in heights {
            let before = heard
            sources.frames.onVideo?(try page.frame(at: y, height: rows))
            await eventually("nothing came of the frame at \(y)") { heard > before }
        }
        session.done()
        let ended = try await capture.value
        return try XCTUnwrap(ended).image
    }

    func testAPageComesOutAsItIs() async throws {
        let page = TestPage(width: 400, height: 1200)
        let image = try await captureOfPage(page, at: [0, 60, 150, 100, 260, 390, 500, 640, 700], rows: 300)
        XCTAssertEqual([image.width, image.height], [400, 1000])
        XCTAssertTrue(try rawBytes(of: image) == Array(page.rgba.prefix(400 * 1000 * 4)), "colours or lines are not the page's")
    }

    func testDoneWithoutMotionDeliversTheArea() async throws {
        let page = TestPage(width: 400, height: 1200)
        let image = try await captureOfPage(page, at: [200, 200, 200], rows: 300)
        XCTAssertEqual([image.width, image.height], [400, 300])
        XCTAssertTrue(try rawBytes(of: image) == Array(page.rgba[(200 * 400 * 4)..<(500 * 400 * 4)]))
    }
}

/// The piece of a display that is captured, pixel for pixel.
final class ScrollingSourceTests: XCTestCase {
    /// A frame of the screen is millions of bytes, thirty times a second. One
    /// of the wrong size is refused at once, so the time is that of handing it
    /// to the stitcher.
    func testAFrameIsHandedToTheStitcherQuickly() throws {
        let stitcher = try StitcherHandle(width: 64, height: 64, maxLength: 1000)
        let frame = Data(count: 2880 * 1800 * 4), clock = ContinuousClock()
        let took = try clock.measure { XCTAssertThrowsError(try stitcher.push(bgra: frame)) }
        XCTAssertLessThan(took, .milliseconds(30))
    }

    private let screen = CGRect(x: 100, y: 0, width: 1440, height: 900)

    func testThePieceIsWholePixelsOfTheDisplay() {
        let piece = PixelPiece(of: CGRect(x: 110.3, y: 100, width: 301, height: 250.5), screenFrame: screen, scale: 2)
        XCTAssertEqual([piece.width, piece.height], [602, 501])
        XCTAssertEqual(piece.rect, CGRect(x: 10.5, y: 549.5, width: 301, height: 250.5))
    }

    /// Unlike a movie's: no even sides, and no largest size.
    func testNothingIsScaledOrCutOff() {
        let piece = PixelPiece(of: CGRect(x: 100, y: 0, width: 5001, height: 2881), screenFrame: CGRect(x: 100, y: 0, width: 5120, height: 2881), scale: 1)
        XCTAssertEqual([piece.width, piece.height], [5001, 2881])
    }

    func testTheStreamShowsNoPointerAndIsPixelForPixel() {
        let piece = PixelPiece(of: CGRect(x: 110, y: 100, width: 300, height: 200), screenFrame: screen, scale: 2)
        let configuration = StreamSource.configuration(of: piece, in: CGColorSpace(name: CGColorSpace.displayP3)!)
        XCTAssertEqual([configuration.width, configuration.height], [600, 400])
        XCTAssertEqual(configuration.sourceRect, CGRect(x: 10, y: 600, width: 300, height: 200))
        XCTAssertFalse(configuration.showsCursor)
        XCTAssertFalse(configuration.capturesAudio)
        XCTAssertEqual(configuration.pixelFormat, kCVPixelFormatType_32BGRA)
        XCTAssertEqual(configuration.colorSpaceName as String, CGColorSpace.displayP3 as String)
        XCTAssertEqual(configuration.minimumFrameInterval, CMTime(value: 1, timescale: 60))
        XCTAssertEqual(configuration.queueDepth, 3)
    }

    /// Named, so that the picture can say which colours it is in.
    func testColoursAreKeptAsWideAsTheDisplays() {
        XCTAssertEqual(ScrollingSource.colorSpace(for: CGColorSpace(name: CGColorSpace.displayP3)!).name, CGColorSpace.displayP3)
        XCTAssertEqual(ScrollingSource.colorSpace(for: CGColorSpace(name: CGColorSpace.adobeRGB1998)!).name, CGColorSpace.displayP3)
        XCTAssertEqual(ScrollingSource.colorSpace(for: CGColorSpace(name: CGColorSpace.sRGB)!).name, CGColorSpace.sRGB)
    }
}
