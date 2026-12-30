import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// Scrolling Capture among the rest of the app, with made-up frames and
/// made-up system-wide keys.
@MainActor
final class ScrollingInAppTests: InAppRecordingCase {
    private var sources: FakeScrollingSources!
    private var chords: FakeChordRegistrar!
    private var beeps = 0
    private let area: ChosenArea = (CGRect(x: 100, y: 100, width: 400, height: 300), CGMainDisplayID(), CGRect(x: 0, y: 0, width: 1440, height: 900))

    override func setUp() async throws {
        try await super.setUp()
        (env.permission as? FakePermission)?.isGranted = true
        sources = FakeScrollingSources(); chords = FakeChordRegistrar(); beeps = 0
        env.scrollingKeys = SessionKeys(chords: chords, escape: FakeCancelKey(), isDown: { _ in false }, later: { _, _ in })
        env.scrolls = FakeScrolls()
        env.scrollingSession = ScrollingSession(sources: sources, watch: FakeRecordingWatch(), makeStitcher: { _, _, _ in FakeStitcher() },
                                                patience: .milliseconds(50))
        env.beep = { [unowned self] in beeps += 1 }
    }

    override func tearDown() async throws {
        if env.scrollingFlow.panels.isOpen { env.scrollingFlow.start.cancel?.onPress?() }
        env.scrollingSession.cancel()
        try await super.tearDown()
    }

    func testScrollingIsRefusedWhileRecording() async throws {
        await session.start(target, RecordingOptions(fps: 15))
        XCTAssertTrue(env.isRecording)
        env.scrollingCapture()
        await eventually("no beep") { beeps == 1 }
        // The way All-In-One goes, with an area.
        var results: [CapturedImage?] = []
        Task { results.append(try await env.scrollingFlow.capture(from: area, on: (area.displayID, area.screenFrame))?.image) }
        await eventually("it was let through") { !results.isEmpty }
        XCTAssertEqual(results.map { $0 == nil }, [true]); XCTAssertEqual(beeps, 2)
        XCTAssertTrue(sources.requests.isEmpty); XCTAssertEqual(chords.registerCount, 0)
        XCTAssertFalse(env.scrollingFlow.panels.isOpen); XCTAssertFalse(env.scrollingFlow.isActive)
        XCTAssertTrue(env.isRecording, "it goes on")
    }

    func testRecordingIsRefusedWhileScrolling() async throws {
        let task = Task { try await env.scrollingFlow.capture(from: area, on: (area.displayID, area.screenFrame)) }
        await eventually("it never started") { env.scrollingSession.state == .capturing }
        XCTAssertTrue(env.scrollingFlow.isActive)
        env.recordScreen()
        XCTAssertEqual(beeps, 1)
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(maker.requests.count, 0)
        XCTAssertEqual(env.scrollingSession.state, .capturing, "it goes on")
        env.scrollingSession.cancel()
        _ = try await task.value
        XCTAssertFalse(env.scrollingFlow.isActive)
    }

    func testWhatInterruptedACaptureIsSaid() throws {
        _ = env.scrollingFlow
        env.scrollingSession.onNotice?("The Mac went to sleep.")
        let panel = try XCTUnwrap(env.notices.panel)
        XCTAssertEqual(panel.title, "Scrolling Capture"); XCTAssertEqual(panel.preview, "The Mac went to sleep.")
    }

    func testTheShortcutStartsIt() {
        XCTAssertTrue(env.otherShortcutActions().map(\.0).contains(.scrollingCapture))
        XCTAssertNil(KeyboardShortcuts.Name.scrollingCapture.initialShortcut)
        XCTAssertFalse(KeyboardShortcuts.Name.captureNames.contains(.scrollingCapture), "it has no variant that only copies")
    }
}
