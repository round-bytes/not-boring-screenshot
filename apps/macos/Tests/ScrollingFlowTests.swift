import AppKit
import Carbon.HIToolbox
import CoreMedia
import XCTest
@testable import NotBoringScreenshot

/// What the user sees and presses, from the choice of the area to the
/// picture: the real overlay and panels (never shown under tests), made-up
/// frames and made-up system-wide keys.
@MainActor
final class ScrollingFlowTests: XCTestCase {
    private var suiteName: String!
    private var shortcuts: ScrollingShortcutStore!
    private var sources: FakeScrollingSources!
    private var stitcher: FakeStitcher!
    private var watch: FakeRecordingWatch!
    private var overlayKey: FakeCancelKey!
    private var sessionKey: FakeCancelKey!
    private var chords: FakeChordRegistrar!
    private var overlay: SelectionOverlayController!
    private var session: ScrollingSession!
    private var flow: ScrollingFlow!
    private var screens: [StageScreen] = []
    private var keysDown: Set<Int> = []
    private var time: MadeUpTime!
    private var settings: AppSettings!
    private var scrolls: FakeScrolls!
    private var notices: FakeNotices!
    /// What is asked before the system asks, and what the user says to it.
    private var questions = 0, wantsToBeAsked = true
    private var settingsOpened = 0
    /// Over the area.
    private var pointer = CGPoint(x: 700, y: 400)
    /// Windows of ours that take a scroll, wherever they are.
    private var windows: [() -> CGRect] = []
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let half = CGRect(x: 288, y: 180, width: 864, height: 540)
    private var stage: ScrollingStage { flow.stage }

    override func setUp() async throws {
        suiteName = "ScrollingFlowTests.\(UUID().uuidString)"
        shortcuts = ScrollingShortcutStore(defaults: UserDefaults(suiteName: suiteName)!, isCloudAvailable: false)
        sources = FakeScrollingSources(); stitcher = FakeStitcher(); watch = FakeRecordingWatch()
        overlayKey = FakeCancelKey(); sessionKey = FakeCancelKey(); chords = FakeChordRegistrar()
        keysDown = []; time = MadeUpTime()
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!); scrolls = FakeScrolls(); notices = FakeNotices()
        (questions, wantsToBeAsked, settingsOpened, pointer) = (0, true, 0, CGPoint(x: 700, y: 400))
        screens = [StageScreen(id: 1, frame: screen, visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805)),
                   StageScreen(id: 2, frame: CGRect(x: 1440, y: 0, width: 800, height: 600), visibleFrame: CGRect(x: 1440, y: 0, width: 800, height: 575))]
        overlay = SelectionOverlayController(screens: { [] }, cancelKey: overlayKey)
        session = ScrollingSession(sources: sources, watch: watch, makeStitcher: { [unowned self] _, _, _ in stitcher }, now: { [time] in time!.now },
                                   patience: .milliseconds(50))
        windows = [{ [unowned self] in stage.controls?.frame ?? .null }]
        flow = makeFlow()
    }

    private func makeFlow(mayStart: @escaping () -> Bool = { true }) -> ScrollingFlow {
        let later: Later.Runner = { [time] in time!.later($0, $1) }
        let autoScroll = AutoScrollSwitch(settings, permission: scrolls, notices: notices, explain: { [unowned self] in
            questions += 1
            XCTAssertFalse(flow.panels.isShown, "nothing of ours covers it"); XCTAssertTrue(overlay.isAside)
            return wantsToBeAsked
        }, openSettings: { [unowned self] in settingsOpened += 1 })
        return ScrollingFlow(session: session, overlay: overlay, shortcuts: shortcuts, autoScroll: autoScroll, scrolls: scrolls,
                             keys: SessionKeys(chords: chords, escape: sessionKey, isDown: { [unowned self] in keysDown.contains($0) }, later: later),
                             stage: ScrollingStage { [unowned self] in screens }, pointer: { [unowned self] in pointer },
                             isCovered: { [unowned self] point in windows.contains { $0().contains(point) } }, now: { [time] in time!.now },
                             later: later, mayStart: mayStart)
    }

    override func tearDown() async throws {
        session.cancel()
        flow = nil; session = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    // MARK: Helpers

    private typealias Result = (image: CapturedImage, displayID: CGDirectDisplayID)?

    /// Asks for the area and returns once the selection is up.
    private func choose() async -> Task<Result, Error> {
        let task = Task { try await flow.capture(from: nil, on: (id: 1, frame: screen)) }
        await eventually("nothing to choose with") { overlay.isAdjusting }
        return task
    }

    /// Goes on until the area is being captured.
    private func start(_ area: CGRect? = nil) async -> Task<Result, Error> {
        let task = await choose()
        if let area { overlay.updateAdjusted { $0.beginAdjusting(area, in: screen) } }
        press("\r", keyCode: 36)
        await eventually("it never started") { session.state == .capturing }
        return task
    }

    private func press(_ characters: String, _ modifiers: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0) {
        _ = overlay.onKey?(keyEvent(characters, modifiers, keyCode: keyCode))
    }

    private func pressStartStop() { chords.registered.first?.action() }

    private func frame() throws -> CMSampleBuffer { try TestMedia.frame(try TestMedia.pixelBuffer(width: 4, height: 3, tone: .grey), at: .zero) }

    /// Sends a frame of which the stitcher says `push`.
    private func scroll(_ push: Push) async throws {
        var came = false
        let usual = session.onPush
        defer { session.onPush = usual }
        session.onPush = {
            usual?($0)
            came = true
        }
        stitcher.say(push)
        sources.frames.onVideo?(try frame())
        await eventually("nothing came of a frame") { came }
    }

    private func assertAllGone(_ message: String, line: UInt = #line) {
        XCTAssertTrue(stage.panels.isEmpty, message, line: line)
        XCTAssertFalse(overlay.isAdjusting, message, line: line)
        XCTAssertFalse(flow.panels.isShown, message, line: line)
        XCTAssertFalse(sessionKey.isEnabled, message, line: line); XCTAssertFalse(overlayKey.isEnabled, message, line: line)
        XCTAssertTrue(chords.registered.isEmpty, message, line: line)
    }

    // MARK: Choosing the area

    func testReturnStartsThenFinishes() async throws {
        let task = await choose()
        XCTAssertEqual(overlay.adjusted?.rect, half, "60% of the screen, centred")
        XCTAssertTrue(flow.panels.isShown)
        XCTAssertEqual(flow.start.text, "Select the area that scrolls, then start.")
        XCTAssertEqual(flow.start.action.name, "Start Capture"); XCTAssertEqual(flow.start.key, "↩")
        press("\r", keyCode: 36)
        await eventually("it never started") { session.state == .capturing }
        XCTAssertFalse(overlay.isAdjusting); XCTAssertFalse(flow.panels.isShown)
        XCTAssertEqual(sources.requests.map(\.rect), [half]); XCTAssertEqual(sources.requests.map(\.displayID), [1])
        XCTAssertEqual(stage.controls?.key, "↩")
        sources.frames.onVideo?(try frame())
        pressStartStop()
        let result = try await task.value
        XCTAssertEqual(result?.displayID, 1); XCTAssertEqual(result?.image.scale, 2)
        assertAllGone("done")
    }

    func testTheButtonsDoWhatTheKeysDo() async throws {
        var task = await choose()
        XCTAssertNil(flow.start.cancel, "Esc leaves")
        overlay.cancel()
        var result = try await task.value
        XCTAssertNil(result); XCTAssertEqual(sources.requests.count, 0); assertAllGone("left")

        task = await choose()
        flow.start.action.performClick()
        await eventually("it never started") { session.state == .capturing }
        try XCTUnwrap(stage.controls?.cancel).performClick()
        result = try await task.value
        XCTAssertNil(result); assertAllGone("cancelled")

        task = await start()
        sources.frames.onVideo?(try frame())
        try XCTUnwrap(stage.controls).action.performClick()
        result = try await task.value
        XCTAssertNotNil(result); assertAllGone("done")
    }

    func testEscCancelsInBothStates() async throws {
        var task = await choose()
        overlayKey.press()
        var result = try await task.value
        XCTAssertNil(result); XCTAssertEqual(sources.requests.count, 0); assertAllGone("while choosing")

        task = await start()
        sources.frames.onVideo?(try frame())
        sessionKey.press()
        result = try await task.value
        XCTAssertNil(result); XCTAssertFalse(stitcher.isFinished); assertAllGone("while capturing")
    }

    /// Both are the same system-wide key: the second to ask for it would not
    /// get it, and giving up the first would leave none.
    func testOnlyOneHoldsEscAtATime() async throws {
        let task = await choose()
        XCTAssertTrue(overlayKey.isEnabled); XCTAssertFalse(sessionKey.isEnabled)
        sessionKey.onEnable = { [unowned self] in XCTAssertFalse(overlayKey.isEnabled, "the overlay still has it") }
        press("\r", keyCode: 36)
        await eventually("it never started") { session.state == .capturing }
        XCTAssertTrue(sessionKey.isEnabled); XCTAssertFalse(overlayKey.isEnabled)
        XCTAssertEqual(sessionKey.enableCount, 1)
        session.cancel()
        _ = try await task.value
    }

    func testOnlyAnAreaCanBeChosen() async throws {
        let task = await choose()
        SelectionView(screenFrame: screen, displayID: 1, controller: overlay).keyDown(with: keyEvent(" ", keyCode: 49))
        XCTAssertEqual(overlay.mode, .area, "Space does not go to picking a window")
        press("\r", .shift, keyCode: 36)
        XCTAssertTrue(overlay.isSelecting, "⇧Return is not Return")
        overlay.cancel()
        _ = try await task.value
    }

    func testAnotherKeyCanStartAndFinish() async throws {
        shortcuts.set(LocalShortcut(key: "g", modifiers: .command), for: .startStop)
        let task = await choose()
        XCTAssertEqual(flow.start.key, "⌘G")
        press("\r", keyCode: 36)
        XCTAssertTrue(overlay.isSelecting, "Return has nothing to do any more")
        press("g", .command, keyCode: 5)
        await eventually("it never started") { session.state == .capturing }
        XCTAssertEqual(chords.registered.map(\.modifiers), [cmdKey])
        XCTAssertEqual(stage.controls?.key, "⌘G")
        session.cancel()
        _ = try await task.value

        shortcuts.set(nil, for: .startStop)
        let another = await choose()
        XCTAssertNil(flow.start.key)
        flow.start.action.performClick()
        await eventually("it never started") { session.state == .capturing }
        XCTAssertTrue(chords.registered.isEmpty); XCTAssertTrue(sessionKey.isEnabled, "Esc does not change")
        session.cancel()
        _ = try await another.value
    }

    /// All-In-One has asked already, with the same overlay.
    func testAGivenAreaIsNotAskedForAgain() async throws {
        let area: ChosenArea = (CGRect(x: 1500, y: 100, width: 300, height: 200), 2, screens[1].frame)
        let choosing = Task { await overlay.adjust(area.rect, displayID: 2, screenFrame: area.screenFrame) }
        await eventually("no overlay") { overlay.isAdjusting }
        overlay.finishAdjusting()
        _ = await choosing.value
        let task = Task { try await flow.capture(from: area, on: (id: 1, frame: screen)) }
        await eventually("it never started") { session.state == .capturing }
        XCTAssertFalse(overlay.isAdjusting, "the overlay is taken down"); XCTAssertFalse(overlayKey.isEnabled)
        XCTAssertEqual(sources.requests.map(\.rect), [area.rect]); XCTAssertEqual(sources.requests.map(\.displayID), [2])
        XCTAssertEqual(stage.dims.map(\.hole), [area.rect, area.rect])
        sources.frames.onVideo?(try frame())
        session.done()
        let result = try await task.value
        XCTAssertEqual(result?.displayID, 2)
    }

    /// All-In-One hands over with its overlay still up.
    func testARefusedStartTakesTheOverlayDown() async throws {
        flow = makeFlow(mayStart: { false })
        let area: ChosenArea = (half, 1, screen)
        let choosing = Task { await overlay.adjust(area.rect, displayID: 1, screenFrame: screen) }
        await eventually("no overlay") { overlay.isAdjusting }
        overlay.finishAdjusting()
        _ = await choosing.value
        XCTAssertTrue(overlay.isAdjusting, "it stays up until it is taken down")
        let result = try await flow.capture(from: area, on: (id: 1, frame: screen))
        XCTAssertNil(result); XCTAssertTrue(sources.requests.isEmpty); XCTAssertFalse(flow.isActive)
        assertAllGone("refused")
    }

    // MARK: The keys

    func testKeysAreHeldOnlyWhileCapturing() async throws {
        let task = await choose()
        XCTAssertTrue(chords.registered.isEmpty); XCTAssertFalse(sessionKey.isEnabled)
        sources.beforeSource = { [unowned self] in XCTAssertTrue(sessionKey.isEnabled, "Esc works while it is starting") }
        press("\r", keyCode: 36)
        await eventually("it never started") { session.state == .capturing }
        XCTAssertTrue(Set(chords.registered.map(\.keyCode)).isSuperset(of: [kVK_Return, kVK_ANSI_KeypadEnter]))
        XCTAssertEqual(Set(chords.registered.map(\.modifiers)), [0])
        XCTAssertTrue(sessionKey.isEnabled)
        sources.frames.onVideo?(try frame())
        session.done()
        // Not only once the picture is made: the next Return is for the app beneath.
        XCTAssertTrue(chords.registered.isEmpty); XCTAssertFalse(sessionKey.isEnabled); XCTAssertTrue(stage.panels.isEmpty)
        _ = try await task.value
        assertAllGone("done")
    }

    func testEverythingGoesAwayHoweverItEnds() async throws {
        let ends: [(String, () throws -> Void)] = [
            ("done", { [unowned self] in session.done() }),
            ("cancelled", { [unowned self] in session.cancel() }),
            ("the display went", { [unowned self] in watch.onEnd?(.displayGone) }),
            ("the stream broke", { [unowned self] in sources.frames.onStopped?(CaptureError.failed("gone")) }),
        ]
        for (name, end) in ends {
            sources.frames = FakeFrameSource(); stitcher = FakeStitcher()
            let task = await start()
            XCTAssertTrue(sessionKey.isEnabled, name); XCTAssertFalse(stage.panels.isEmpty, name)
            sources.frames.onVideo?(try frame())
            try end()
            _ = try await task.value
            assertAllGone(name)
        }
        sources.error = CaptureError.failed("no stream")
        let task = await choose()
        press("\r", keyCode: 36)
        do {
            _ = try await task.value
            XCTFail("a failed start is told")
        } catch {}
        assertAllGone("it did not start")
    }

    /// Return is still down from starting: it repeats, and is not Done.
    func testAHeldReturnDoesNotFinish() async throws {
        keysDown = [kVK_Return]
        let task = await start()
        sources.frames.onVideo?(try frame())
        pressStartStop()
        XCTAssertEqual(session.state, .capturing)
        time.pass(0.05)
        pressStartStop()
        XCTAssertEqual(session.state, .capturing, "still down")
        keysDown = []
        time.pass(0.05)
        pressStartStop()
        XCTAssertNotEqual(session.state, .capturing)
        let result = try await task.value
        XCTAssertNotNil(result)
    }

    // MARK: What is on the screen

    func testEverythingButThePanelLetsClicksThrough() async throws {
        stitcher.direction = .vertical
        let task = await start()
        sources.frames.onVideo?(try frame())
        try await scroll(.appended(added: 40))
        await eventually("no preview") { stage.preview != nil }
        let controls = try XCTUnwrap(stage.controls)
        XCTAssertEqual(stage.dims.count, 2); XCTAssertEqual(stage.panels.count, 4)
        for panel in stage.panels {
            XCTAssertEqual(panel.ignoresMouseEvents, panel !== controls, panel.className)
            XCTAssertFalse(panel.canBecomeKey, "the app beneath keeps the keyboard")
            XCTAssertFalse(panel is AppearsInCaptures, "never in the picture")
        }
        XCTAssertTrue(controls.action.body.worksWhileInactive); XCTAssertEqual(controls.cancel?.body.worksWhileInactive, true)
        XCTAssertEqual(stage.dims.map(\.hole), [half, half])
        XCTAssertFalse(controls.frame.intersects(half))
        session.cancel()
        _ = try await task.value
    }

    func testThePanelSaysWhatToDoAndHowLongItIs() async throws {
        stitcher.direction = .vertical
        let task = await start()
        let controls = try XCTUnwrap(stage.controls), size = controls.frame.size
        XCTAssertEqual(controls.text, "Scroll slowly. Press Done when you reach the end."); XCTAssertEqual(controls.lengthText, "")
        XCTAssertFalse(controls.saysSomething, "the buttons are enough")
        try await scroll(.appended(added: 1240))
        XCTAssertEqual(controls.lengthText, "\(1240.formatted()) px")
        try await scroll(.full)
        XCTAssertEqual(controls.text, "This is the longest capture the app can keep."); XCTAssertTrue(controls.saysSomething)
        XCTAssertEqual(controls.frame.size, size, "it stays as large as it is")
        session.cancel()
        _ = try await task.value
    }

    /// One frame that cannot be placed is nothing to tell anyone about.
    func testAShortLossIsNotShown() async throws {
        let task = await start()
        let controls = try XCTUnwrap(stage.controls), usual = controls.text
        try await scroll(.lost)
        XCTAssertEqual(session.hint, .lost); XCTAssertEqual(controls.text, usual)
        time.pass(0.2)
        try await scroll(.appended(added: 10))
        try await scroll(.lost)
        // The wait of the first loss is over; the second has just begun.
        time.pass(0.2)
        XCTAssertEqual(controls.text, usual)
        time.pass(0.1)
        XCTAssertEqual(controls.text, "Lost track. Scroll back a little.")
        try await scroll(.appended(added: 10))
        XCTAssertEqual(controls.text, usual, "at once")
        session.cancel()
        _ = try await task.value
    }

    func testEveryHintFitsThePanel() {
        let panel = ScrollingPanel.controls()
        for line in ScrollingHint.allCases.map(\.line) + AutoScroller.State.allCases.compactMap(\.line) {
            XCTAssertFalse(line.isEmpty)
            panel.text = line
            XCTAssertLessThanOrEqual(panel.textWidth, panel.frame.width - 2 * ScrollingPanel.inset, line)
        }
    }

    func testThePreviewShowsOnceThereIsMoreThanTheArea() async throws {
        let task = await start()
        try await scroll(.first)
        XCTAssertNil(stage.preview, "the area itself is on the screen")
        stitcher.direction = .vertical
        try await scroll(.appended(added: 40))
        await eventually("no preview") { stage.preview != nil }
        XCTAssertEqual(try XCTUnwrap(stage.preview).frame.minX, half.maxX + 10)
        session.cancel()
        _ = try await task.value
        XCTAssertNil(stage.preview)
    }

    func testItFollowsRearrangedDisplays() async throws {
        let task = await start()
        let frame = try XCTUnwrap(stage.controls).frame
        screens[0] = StageScreen(id: 1, frame: screen.offsetBy(dx: 0, dy: 300), visibleFrame: CGRect(x: 0, y: 370, width: 1440, height: 805))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        XCTAssertEqual(stage.dims.map(\.hole), Array(repeating: half.offsetBy(dx: 0, dy: 300), count: 2))
        XCTAssertEqual(stage.controls?.frame, frame.offsetBy(dx: 0, dy: 300))
        session.cancel()
        _ = try await task.value
    }

    // MARK: Auto-Scroll's switch

    private var toggle: CheckPill { flow.start.autoScroll! }

    /// What came of a choice that was to end by itself.
    private func ended(_ task: Task<Result, Error>, _ message: String, line: UInt = #line) async throws -> Result {
        await eventually(message, line: line) { !flow.isActive }
        if flow.isActive { overlay.cancel() }
        return try await task.value
    }

    func testSwitchWithPermissionTurnsOn() async throws {
        let task = await choose()
        XCTAssertFalse(toggle.isOn); XCTAssertEqual(toggle.name, "Auto-Scroll")
        toggle.performClick()
        XCTAssertTrue(toggle.isOn); XCTAssertTrue(settings.scrollingAutoScroll)
        toggle.performClick()
        XCTAssertFalse(toggle.isOn); XCTAssertFalse(settings.scrollingAutoScroll)
        toggle.performClick()
        overlay.cancel()
        _ = try await task.value
        XCTAssertTrue(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).scrollingAutoScroll, "it is remembered")
        let another = await choose()
        XCTAssertTrue(toggle.isOn); XCTAssertEqual(questions, 0); XCTAssertEqual(scrolls.requests, 0); XCTAssertTrue(notices.shown.isEmpty)
        overlay.cancel()
        _ = try await another.value
        settings.scrollingAutoScroll = false
        let last = await choose()
        XCTAssertFalse(toggle.isOn, "it shows what is set")
        overlay.cancel()
        _ = try await last.value
    }

    func testSwitchWithoutPermissionAsksOnceAndStaysOffWhenRefused() async throws {
        (scrolls.isGranted, scrolls.isUndecided) = (false, true)
        let task = await choose()
        XCTAssertEqual(questions, 0, "not before it is turned on")
        // Twice, as fast as one can.
        toggle.performClick(); toggle.performClick()
        await eventually("it was not asked for") { scrolls.requests == 1 }
        let result = try await ended(task, "the system's question would be under the overlay")
        XCTAssertNil(result); assertAllGone("asking")
        await eventually("nothing was said") { !notices.shown.isEmpty }
        XCTAssertEqual(questions, 1); XCTAssertFalse(settings.scrollingAutoScroll)
        XCTAssertEqual(notices.shown.map(\.title), ["Auto-Scroll Off"])
        XCTAssertEqual(notices.shown.last?.detail, "Allow this app under Accessibility in System Settings, then turn Auto-Scroll on again.")
        XCTAssertNil(notices.shown.last?.action, "the question has a button of its own")

        // The question is still there, or was answered with no.
        let another = await choose()
        toggle.performClick()
        XCTAssertFalse(toggle.isOn); XCTAssertEqual(questions, 1); XCTAssertEqual(scrolls.requests, 1); XCTAssertTrue(overlay.isAdjusting)
        XCTAssertEqual(notices.shown.count, 2)
        XCTAssertEqual(notices.shown.last?.detail, "macOS does not allow this app to scroll for you. You can still scroll yourself.")
        notices.shown.last?.action?.run()
        XCTAssertEqual(settingsOpened, 1)
        _ = try await ended(another, "the overlay would cover System Settings")
        assertAllGone("the settings")

        // Allowed there meanwhile.
        scrolls.isGranted = true
        let last = await choose()
        toggle.performClick()
        XCTAssertTrue(toggle.isOn); XCTAssertEqual(scrolls.requests, 1)
        overlay.cancel()
        _ = try await last.value
    }

    func testNotNowAsksNothingAndKeepsTheChoice() async throws {
        (scrolls.isGranted, scrolls.isUndecided, wantsToBeAsked) = (false, true, false)
        let task = await choose()
        toggle.performClick()
        await eventually("nothing was asked") { questions == 1 && !overlay.isAside }
        XCTAssertEqual(scrolls.requests, 0); XCTAssertFalse(toggle.isOn); XCTAssertTrue(notices.shown.isEmpty)
        XCTAssertTrue(flow.panels.isShown); XCTAssertTrue(overlay.isAdjusting)
        // The user said no to a sentence of ours, not to the system.
        await Task.yield()
        toggle.performClick()
        await eventually("it cannot be turned on any more") { questions == 2 && !overlay.isAside }
        press("\r", keyCode: 36)
        await eventually("it never started") { session.state == .capturing }
        XCTAssertEqual(stage.controls?.text, "Scroll slowly. Press Done when you reach the end.", "scrolling oneself works as before")
        session.cancel()
        _ = try await task.value
    }

    /// Taken back in System Settings since it was turned on.
    func testWhatIsNotAllowedAnyMoreIsOffAgain() async throws {
        settings.scrollingAutoScroll = true
        (scrolls.isGranted, scrolls.isUndecided) = (false, false)
        let task = await choose()
        XCTAssertFalse(toggle.isOn); XCTAssertFalse(settings.scrollingAutoScroll); XCTAssertEqual(notices.shown.count, 1)
        // macOS does not ask again what it has an answer to.
        toggle.performClick()
        XCTAssertEqual(notices.shown.count, 2); XCTAssertNotNil(notices.shown.last?.action, "only its settings help")
        overlay.cancel()
        _ = try await task.value

        // All-In-One goes on with the area, and the user scrolls.
        settings.scrollingAutoScroll = true
        let another = Task { try await flow.capture(from: (half, 1, screen), on: (id: 1, frame: screen)) }
        await eventually("it never started") { session.state == .capturing }
        XCTAssertFalse(settings.scrollingAutoScroll); XCTAssertEqual(notices.shown.count, 3)
        try await scroll(.first)
        time.pass(2)
        XCTAssertTrue(scrolls.steps.isEmpty); XCTAssertEqual(questions, 0); XCTAssertEqual(scrolls.requests, 0)
        session.cancel()
        _ = try await another.value
    }

    /// Start Capture is under the middle of the area, the switch beside it.
    func testTheSwitchHasItsPlaceBesideTheButton() {
        let panel = ScrollingPanel.start(), toggle = panel.autoScroll!
        XCTAssertEqual(panel.action.frame.midX, panel.frame.width / 2, accuracy: 1)
        XCTAssertEqual(toggle.frame.minX - panel.action.frame.maxX, ChromeDrawing.floatingPillSpacing); XCTAssertLessThanOrEqual(toggle.frame.maxX, panel.frame.width)
        XCTAssertEqual(panel.frame.height, 32); XCTAssertFalse(panel.saysSomething)
        XCTAssertNil(ScrollingPanel.controls().autoScroll)
    }

    /// Cancel and Done, in the middle, stay where they are when a line shows.
    func testTheButtonsStayWhenThereIsSomethingToSay() throws {
        let panel = ScrollingPanel.controls(), cancel = try XCTUnwrap(panel.cancel), before = [cancel.frame, panel.action.frame, panel.frame]
        XCTAssertEqual(before[1].minX - before[0].maxX, ChromeDrawing.floatingPillSpacing)
        XCTAssertEqual((before[0].minX + before[1].maxX) / 2, panel.frame.width / 2, accuracy: 1)
        XCTAssertEqual(before[1].maxY, panel.frame.height, "at the top, next to the area")
        panel.text = ScrollingHint.lost.line
        XCTAssertTrue(panel.saysSomething); XCTAssertEqual([cancel.frame, panel.action.frame, panel.frame], before)
        panel.text = ScrollingHint.scroll.line
        XCTAssertFalse(panel.saysSomething)
    }

    // MARK: Auto-Scroll

    /// Starts one that scrolls by itself, up to its first step.
    private func startItself() async throws -> Task<Result, Error> {
        settings.scrollingAutoScroll = true
        let task = await start()
        try await scroll(.first)
        time.pass(0.32)
        XCTAssertEqual(scrolls.steps.count, 1)
        return task
    }

    func testItScrollsAndSaysSo() async throws {
        settings.scrollingAutoScroll = true
        stitcher.direction = .horizontal
        let task = await start()
        let controls = try XCTUnwrap(stage.controls)
        XCTAssertEqual(controls.text, "Scrolling for you. Press Done to stop here.", "from the beginning")
        time.pass(1)
        XCTAssertTrue(scrolls.steps.isEmpty, "no picture came yet")
        try await scroll(.first)
        time.pass(0.32)
        XCTAssertEqual(scrolls.steps, [.init(points: 120, axis: .vertical)])
        try await scroll(.appended(added: 240))
        await eventually("no preview") { stage.preview != nil }
        time.pass(0.06)
        XCTAssertEqual(scrolls.steps.last, .init(points: 120, axis: .horizontal), "the way the capture grows")
        time.pass(1.2)
        XCTAssertEqual(controls.text, "Nothing more to scroll. Press Done.")
        XCTAssertEqual(session.state, .capturing, "it waits for Done")
        // The user scrolls on.
        try await scroll(.lost)
        time.pass(0.32)
        XCTAssertEqual(controls.text, "Lost track. Scroll back a little.")
        try await scroll(.revisited)
        XCTAssertEqual(controls.text, "Nothing more to scroll. Press Done.")
        session.done()
        let result = try await task.value
        XCTAssertNotNil(result)
    }

    func testItDoesNotScrollWhenItIsOff() async throws {
        let task = await start()
        try await scroll(.first)
        time.pass(3)
        XCTAssertTrue(scrolls.steps.isEmpty)
        session.cancel()
        _ = try await task.value
    }

    /// Over the area with none of our own windows between, wherever it is.
    func testItWaitsForThePointer() async throws {
        // The panel has nowhere to go but into the area.
        screens.removeLast()
        settings.scrollingAutoScroll = true
        let task = await start(screen)
        let controls = try XCTUnwrap(stage.controls)
        pointer = CGPoint(x: controls.frame.midX, y: controls.frame.midY)
        XCTAssertTrue(screen.contains(pointer))
        try await scroll(.first)
        time.pass(1)
        XCTAssertTrue(scrolls.steps.isEmpty)
        XCTAssertEqual(controls.text, "Move the pointer over the area to scroll it.")
        pointer = CGPoint(x: controls.frame.midX, y: controls.frame.maxY + 20)
        time.pass(0.04)
        XCTAssertEqual(scrolls.steps.count, 1); XCTAssertEqual(controls.text, "Scrolling for you. Press Done to stop here.")
        // A pinned picture would be faded by it, a thumbnail would swallow it.
        windows.append { [pointer] in CGRect(x: pointer.x - 50, y: pointer.y - 50, width: 100, height: 100) }
        time.pass(1)
        XCTAssertEqual(scrolls.steps.count, 1); XCTAssertEqual(flow.scroller.state, .pointerOutside)
        windows.removeLast()
        time.pass(0.04)
        XCTAssertEqual(scrolls.steps.count, 2)
        let inside = pointer
        pointer = CGPoint(x: screen.midX, y: screen.maxY + 10)
        time.pass(1)
        XCTAssertEqual(scrolls.steps.count, 2, "outside the area"); XCTAssertEqual(flow.scroller.state, .pointerOutside)
        pointer = inside
        time.pass(0.04)
        XCTAssertEqual(scrolls.steps.count, 3)
        session.cancel()
        _ = try await task.value
    }

    /// It finds its own way back, and asks for help only when it cannot.
    func testLosingThePlaceIsSaidOnlyWhenItGivesUp() async throws {
        let task = try await startItself(), controls = try XCTUnwrap(stage.controls)
        try await scroll(.lost)
        time.pass(0.32)
        XCTAssertEqual(session.hint, .lost); XCTAssertEqual(controls.text, "Scrolling for you. Press Done to stop here.")
        for _ in 0..<20 where flow.scroller.isGoingOn {
            try await scroll(.lost)
            time.pass(0.08)
        }
        XCTAssertEqual(flow.scroller.state, .off); XCTAssertEqual(controls.text, "Lost track. Scroll back a little.")
        try await scroll(.revisited)
        XCTAssertEqual(controls.text, "Scroll slowly. Press Done when you reach the end.", "it is the user's now")
        session.cancel()
        _ = try await task.value
    }

    func testBeingStuckStopsIt() async throws {
        let task = try await startItself()
        try await scroll(.ambiguous)
        time.pass(2)
        XCTAssertEqual(flow.scroller.state, .scrolling)
        try await scroll(.ambiguous)
        XCTAssertEqual(flow.scroller.state, .off); XCTAssertEqual(stage.controls?.text, "Can't line this up. Scroll back, pause any video, or press Done.")
        session.cancel()
        _ = try await task.value
    }

    /// What the last one ended with is not said of the next.
    func testEveryCaptureSaysItsOwn() async throws {
        let task = try await startItself()
        try await scroll(.ambiguous)
        time.pass(2)
        try await scroll(.ambiguous)
        XCTAssertEqual(stage.controls?.text, ScrollingHint.stuck.line)
        session.cancel()
        _ = try await task.value
        let another = await start()
        XCTAssertEqual(stage.controls?.text, "Scrolling for you. Press Done to stop here.")
        session.cancel()
        _ = try await another.value
    }

    func testFullDoneCancelAndInterruptionStopIt() async throws {
        let ends: [(String, () throws -> Void)] = [
            ("done", { [unowned self] in session.done() }),
            ("cancelled", { [unowned self] in session.cancel() }),
            ("the display went", { [unowned self] in watch.onEnd?(.displayGone) }),
            ("the stream broke", { [unowned self] in sources.frames.onStopped?(CaptureError.failed("gone")) }),
        ]
        for (name, end) in ends {
            sources.frames = FakeFrameSource(); stitcher = FakeStitcher(); scrolls = FakeScrolls(); flow = makeFlow()
            let task = try await startItself()
            try end()
            _ = try await task.value
            time.pass(2)
            XCTAssertEqual(scrolls.steps.count, 1, name); XCTAssertEqual(flow.scroller.state, .off, name)
        }
        sources.frames = FakeFrameSource(); stitcher = FakeStitcher(); scrolls = FakeScrolls(); flow = makeFlow()
        let task = try await startItself()
        try await scroll(.full)
        time.pass(2)
        XCTAssertEqual(scrolls.steps.count, 1); XCTAssertEqual(stage.controls?.text, "This is the longest capture the app can keep.")
        session.done()
        _ = try await task.value
    }
}

/// Where the preview goes beside the area.
final class ScrollingLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 70, width: 1440, height: 805)

    private func place(_ image: CGSize, _ axis: Axis, beside area: CGRect, avoiding: CGRect = .zero) -> CGRect {
        ScrollingLayout.preview(of: image, along: axis, beside: area, on: screen, avoiding: avoiding)
    }

    func testPreviewGoesRightThenLeftThenInside() {
        let tall = CGSize(width: 200, height: 640)
        let area = CGRect(x: 400, y: 300, width: 600, height: 400)
        XCTAssertEqual(place(tall, .vertical, beside: area), CGRect(x: 1010, y: 300, width: 180, height: 575), "from the area's foot to the top of the screen")
        XCTAssertEqual(place(tall, .vertical, beside: area.offsetBy(dx: 300, dy: 0)), CGRect(x: 510, y: 300, width: 180, height: 575), "left")
        XCTAssertEqual(place(tall, .vertical, beside: CGRect(x: 0, y: 0, width: 1440, height: 900)), CGRect(x: 1270, y: 353, width: 160, height: 512),
                       "inside, on the part of the screen that is free")
    }

    func testItIsAtMost300WideAndNoWiderThanTheArea() {
        let area = CGRect(x: 400, y: 300, width: 600, height: 400)
        XCTAssertEqual(place(CGSize(width: 640, height: 600), .vertical, beside: area), CGRect(x: 1010, y: 300, width: 300, height: 281))
        XCTAssertEqual(place(CGSize(width: 640, height: 600), .vertical, beside: CGRect(x: 288, y: 300, width: 864, height: 400)).width, 278, "as wide as there is room")
        XCTAssertEqual(place(CGSize(width: 100, height: 200), .vertical, beside: CGRect(x: 400, y: 300, width: 80, height: 400)).width, 80)
    }

    /// Buttons above a low area are wider than it is.
    func testPreviewIsBesideButtonsAboveTheArea() {
        let area = CGRect(x: 600, y: 72, width: 100, height: 200), controls = CGRect(x: 500, y: 290, width: 300, height: 70)
        XCTAssertFalse(place(CGSize(width: 200, height: 4000), .vertical, beside: area, avoiding: controls).intersects(controls))
    }

    /// It gets narrower as the capture gets longer: that alone moves it
    /// nowhere.
    func testItStaysOnItsSideAsTheCaptureGrows() {
        let area = CGRect(x: 500, y: 300, width: 800, height: 400)
        for height in stride(from: CGFloat(450), to: 9000, by: 350) {
            let frame = place(CGSize(width: 800, height: height), .vertical, beside: area)
            XCTAssertEqual(frame.maxX, area.minX - 10, "\(height)"); XCTAssertEqual(frame.minY, area.minY); XCTAssertGreaterThanOrEqual(frame.width, 1)
        }
    }

    func testPreviewOfASidewaysCaptureKeepsClearOfThePanel() {
        let wide = CGSize(width: 640, height: 160), area = CGRect(x: 400, y: 300, width: 600, height: 400)
        XCTAssertEqual(place(wide, .horizontal, beside: area), CGRect(x: 400, y: 168, width: 480, height: 120), "below")
        let panel = CGRect(x: 520, y: 224, width: 360, height: 64)
        XCTAssertEqual(place(wide, .horizontal, beside: area, avoiding: panel), CGRect(x: 400, y: 712, width: 480, height: 120), "above")
        let high = area.offsetBy(dx: 0, dy: 100)
        XCTAssertEqual(place(wide, .horizontal, beside: high, avoiding: panel.offsetBy(dx: 0, dy: 100)), CGRect(x: 400, y: 192, width: 480, height: 120), "under the panel")
        let all = place(wide, .horizontal, beside: CGRect(x: 0, y: 0, width: 1440, height: 900), avoiding: CGRect(x: 540, y: 82, width: 360, height: 64))
        XCTAssertEqual(all, CGRect(x: 12, y: 743, width: 480, height: 120), "inside, at the top")
    }

    func testItIsAlwaysOnTheScreen() {
        for image in [CGSize(width: 640, height: 200), CGSize(width: 200, height: 640), CGSize(width: 640, height: 2), CGSize(width: 2, height: 640)] {
            for axis in [Axis.vertical, .horizontal] {
                for x in stride(from: CGFloat(0), to: 1400, by: 200) {
                    for y in stride(from: CGFloat(0), to: 880, by: 80) {
                        for side in [CGSize(width: 30, height: 30), CGSize(width: 1440 - x, height: 900 - y), CGSize(width: 40, height: 900 - y)] {
                            let area = CGRect(origin: CGPoint(x: x, y: y), size: side), frame = place(image, axis, beside: area)
                            XCTAssertTrue(screen.insetBy(dx: -0.5, dy: -0.5).contains(frame), "\(image) \(axis) \(area): \(frame)")
                            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 1)
                        }
                    }
                }
            }
        }
    }
}

/// The dimming round the area.
@MainActor
final class AreaDimTests: XCTestCase {
    /// The area itself is as it was, up to its edges.
    func testTheAreaIsLeftAsItIs() throws {
        let dim = DimPanel(screenFrame: CGRect(x: 0, y: 0, width: 200, height: 120)), hole = CGRect(x: 50, y: 40, width: 80, height: 30)
        dim.hole = hole
        let view = try XCTUnwrap(dim.contentView)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / 200
        func alpha(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
            try XCTUnwrap(rep.colorAt(x: Int(x * scale), y: Int((120 - y) * scale))).alphaComponent
        }
        for point in [CGPoint(x: 50.2, y: 55), CGPoint(x: 129.6, y: 55), CGPoint(x: 90, y: 40.4), CGPoint(x: 90, y: 69.4), CGPoint(x: 90, y: 55)] {
            XCTAssertEqual(try alpha(point.x, point.y), 0, "\(point) is in the area")
        }
        for point in [CGPoint(x: 49, y: 55), CGPoint(x: 131, y: 55), CGPoint(x: 90, y: 38), CGPoint(x: 90, y: 72), CGPoint(x: 20, y: 20)] {
            XCTAssertEqual(try alpha(point.x, point.y), 0.5, accuracy: 0.02, "\(point) is dimmed")
        }
    }
}
