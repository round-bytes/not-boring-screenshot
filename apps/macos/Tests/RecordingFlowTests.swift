import AppKit
import AVFoundation
import CoreMedia
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// Where the controls go beside what is being recorded.
final class ControlsPlacementTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 70, width: 1440, height: 805), other = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
    private let size = CGSize(width: 240, height: 40)

    private func place(_ area: CGRect, others: [CGRect] = []) -> CGRect {
        ControlsPlacement.frame(size: size, area: area, screen: screen, others: others, gap: 12)
    }

    func testControlsPanelPlacement() {
        XCTAssertEqual(place(CGRect(x: 400, y: 300, width: 600, height: 400)), CGRect(x: 580, y: 248, width: 240, height: 40), "below, in the middle")
        XCTAssertEqual(place(CGRect(x: 400, y: 100, width: 600, height: 400)), CGRect(x: 580, y: 512, width: 240, height: 40), "above")
        let tall = CGRect(x: 0, y: 90, width: 1440, height: 760)
        XCTAssertEqual(place(tall, others: [other]), CGRect(x: 2280, y: 12, width: 240, height: 40), "on the other display")
        XCTAssertEqual(place(tall), CGRect(x: 600, y: 102, width: 240, height: 40), "inside, there is nowhere else")
        XCTAssertEqual(place(CGRect(x: 0, y: 0, width: 1440, height: 900)), CGRect(x: 600, y: 82, width: 240, height: 40), "clear of the Dock")
    }

    func testTheyCoverTheAreaOnlyWhenThereIsNoRoom() {
        for others in [[], [other]] {
            for x in stride(from: CGFloat(0), to: 1400, by: 200) {
                for y in stride(from: CGFloat(0), to: 880, by: 40) {
                    for side in [CGSize(width: 20, height: 20), CGSize(width: 1440 - x, height: 900 - y), CGSize(width: 40, height: 900 - y)] {
                        let area = CGRect(origin: CGPoint(x: x, y: y), size: side)
                        let frame = place(area, others: others)
                        XCTAssertEqual(frame.size, size)
                        XCTAssertTrue(screen.contains(frame) || others.contains { $0.contains(frame) }, "\(area): \(frame)")
                        guard frame.intersects(area) else { continue }
                        XCTAssertTrue(others.isEmpty, "\(area): \(frame)")
                        XCTAssertLessThan(area.minY - screen.minY, 60); XCTAssertLessThan(screen.maxY - area.maxY, 60)
                    }
                }
            }
        }
    }
}

@MainActor
final class FakeNotices: NoticePresenting {
    private(set) var shown: [Notice] = []
    func show(_ notice: Notice) { shown.append(notice) }
}

/// Choosing what to record, the countdown, and what is on screen meanwhile,
/// with the real overlay and panels (never shown under tests) and a made-up
/// source.
@MainActor
final class RecordingFlowTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var shortcuts: RecordingShortcutStore!
    private var maker: FakeSourceMaker!
    private var microphones: FakeMicrophones!
    private var cameras: FakeCameras!
    private var keys: FakeKeys!
    private var clicks: FakeClicks!
    private var focus: FakeFocus!
    private var pointerAt = CGPoint(x: 720, y: 450)
    private var notices: FakeNotices!
    private var settingsOpened: [RecordingPermission] = []
    private var clock: TestClock!
    private var capturer: FakeCapturer!
    private var key: FakeCancelKey!
    private var timerKey: FakeCancelKey!
    private var seconds: FakeTicker!
    private var beat: FakeTicker!
    private var displays: FakeDisplays!
    private var overlay: SelectionOverlayController!
    private var allInOne: AllInOneController!
    private var session: RecordingSession!
    private var flow: RecordingFlow!
    private var coordinator: CaptureCoordinator!
    private var finished: [Capture] = []
    /// What each of them was recorded for.
    private var purposes: [MediaType] = []
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let half = CGRect(x: 288, y: 180, width: 864, height: 540)
    private let w1 = WindowInfo(id: 7, frame: CGRect(x: 100, y: 200, width: 400, height: 300), appName: "A", title: "T")
    private var stage: RecordingStage { flow.stage }
    private var screens: [StageScreen] = []
    /// Where the windows are now; none for one that is not on the screen.
    private var windowFrames: [CGWindowID: CGRect] = [:]
    private var looks = 0

    override func setUp() async throws {
        tmp = try makeTempFolder("RecordingFlowTests")
        suiteName = "RecordingFlowTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        shortcuts = RecordingShortcutStore(defaults: settings.userDefaults, isCloudAvailable: false)
        maker = FakeSourceMaker(); microphones = FakeMicrophones(); notices = FakeNotices(); settingsOpened = [];
        cameras = FakeCameras(); keys = FakeKeys(); clicks = FakeClicks(); focus = FakeFocus(); clock = TestClock(); capturer = FakeCapturer(); displays = FakeDisplays()
        key = FakeCancelKey(); timerKey = FakeCancelKey(); seconds = FakeTicker(); beat = FakeTicker()
        finished = []; purposes = []; windowFrames = [w1.id: w1.frame]; looks = 0
        screens = [StageScreen(id: 1, frame: screen, visibleFrame: CGRect(x: 0, y: 70, width: 1440, height: 805)),
                   StageScreen(id: 2, frame: CGRect(x: 1440, y: 0, width: 800, height: 600), visibleFrame: CGRect(x: 1440, y: 0, width: 800, height: 575))]
        overlay = SelectionOverlayController(screens: { [] }, cancelKey: key)
        allInOne = AllInOneController(overlay: overlay)
        let store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        session = RecordingSession(store: store, sources: maker, microphones: microphones, watch: FakeRecordingWatch(), ticker: beat, now: { [clock] in clock!.now })
        session.onFinished = { [unowned self] in finished.append($0); purposes.append($1) }
        flow = RecordingFlow(session: session, overlay: overlay, settings: settings, shortcuts: shortcuts,
                             inputs: RecordingInputs(microphones: microphones, cameras: cameras, keys: keys, clicks: clicks), notices: notices,
                             openSettings: { [unowned self] in settingsOpened.append($0) },
                             countdown: SelfTimerController(name: "Recording", ticker: seconds, cancelKey: timerKey, displays: displays, settle: {}),
                             displays: displays, stage: RecordingStage { [unowned self] in screens },
                             windowDisplay: { [unowned self] rect in
                                 screens.first { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }.map { ($0.id, $0.frame) }
                             },
                             windowFrame: { [unowned self] in
                                 looks += 1
                                 return windowFrames[$0]
                             }, focus: focus, pointer: { [unowned self] in pointerAt }, shapes: PointerShapes { .pointingHand })
        let permission = FakePermission(); permission.isGranted = true
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(), selection: overlay, presenter: FakePresenter(),
            errors: FakeErrors(), store: store, settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { false }, displays: displays, sound: FakeSound(), modifierFlags: { [] }, allInOne: allInOne, recording: flow)
    }

    override func tearDown() async throws {
        await session.discard()
        flow = nil; session = nil; coordinator = nil
        try? FileManager.default.removeItem(at: tmp)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    // MARK: Helpers

    /// Asks to record, runs `body` once the selection is up, and waits until
    /// the recording has begun or the user left.
    private func open(_ body: () async throws -> Void) async throws {
        let task = Task { await coordinator.startRecording() }
        for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
        guard overlay.isAdjusting else { return XCTFail("nothing to choose with") }
        try await body()
        if key.isEnabled { XCTFail("still choosing"); overlay.cancel() }
        await task.value
        XCTAssertFalse(overlay.isAdjusting, "taken down whatever happened")
        XCTAssertFalse(flow.chooser.panels.isShown)
    }

    private func press(_ characters: String, _ modifiers: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0) {
        _ = overlay.onKey?(keyEvent(characters, modifiers, keyCode: keyCode))
    }

    private func pressReturn() { press("\r", keyCode: 36) }

    private func record(_ area: CGRect? = nil) async throws {
        try await open {
            if let area { overlay.updateAdjusted { $0.beginAdjusting(area, in: screen) } }
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording)
    }

    private func film(seconds: Double) throws {
        let picture = try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm)
        for _ in 0..<Int((seconds * 10).rounded()) {
            maker.sources.last?.onVideo?(try TestMedia.frame(picture, at: clock.now))
            clock.advance(0.1)
        }
        beat.advance()
    }

    private func until(_ state: RecordingState) async throws {
        for _ in 0..<3000 where session.state != state { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(session.state, state)
    }

    // MARK: The pointer

    func testThePointerIsFollowedWhileRecording() async throws {
        try await record()
        try film(seconds: 0.5)
        try await Task.sleep(for: .milliseconds(100))
        await session.stop()
        let movie = try XCTUnwrap(finished.first).fileURL
        let track = ClickTrack.read(beside: movie)
        XCTAssertEqual(track.pointsWide, Double(half.width))
        XCTAssertEqual(track.pointer.first?.x, 0.5)
        XCTAssertEqual(track.shapes.count, 1); XCTAssertEqual(track.looks.map(\.index), [0], "a hand all along")
        XCTAssertEqual(track.pointer.first?.y, 0.5)
        XCTAssertFalse(PointerTake.exists(beside: movie))
    }

    func testARecordingWhosePointerIsEditedLaterIsTakenWithoutIt() async throws {
        settings.editPointerLater = true
        try await record()
        XCTAssertEqual(maker.requests.last?.1.showsCursor, false)
        try film(seconds: 0.5)
        try await Task.sleep(for: .milliseconds(100))
        await session.stop()
        let movie = try XCTUnwrap(finished.first).fileURL
        XCTAssertTrue(PointerTake.exists(beside: movie))
        XCTAssertTrue(FileManager.default.fileExists(atPath: movie.path))
    }

    // MARK: Do Not Disturb

    private func asked(_ expected: [Bool]) async throws {
        for _ in 0..<1000 where focus.asked != expected { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertEqual(focus.asked, expected)
    }

    func testDoNotDisturbIsOnForTheRecordingOnly() async throws {
        settings.hideNotificationsInRecordings = true
        try await record()
        try await asked([true])
        await session.restart()
        try await until(.recording)
        try film(seconds: 0.5)
        await session.stop()
        try await asked([true, false])
    }

    func testDoNotDisturbIsLeftAloneUnlessChosen() async throws {
        try await record()
        await session.discard()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(focus.asked, [])
    }

    func testWithoutTheShortcutsTheUserIsToldAndNothingIsTurnedOff() async throws {
        settings.hideNotificationsInRecordings = true
        focus.works = false
        try await record()
        try await asked([true])
        for _ in 0..<100 where notices.shown.isEmpty { await Task.yield() }
        XCTAssertEqual(notices.shown.map(\.title), ["Do Not Disturb was not turned on"])
        await session.discard()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(focus.asked, [true])
    }

    // MARK: Choosing

    func testReturnStartsVideo() async throws {
        try await open {
            XCTAssertEqual(overlay.adjusted?.rect, half, "60% of the screen, centred")
            XCTAssertTrue(flow.chooser.panels.isShown)
            XCTAssertEqual(bar.listPanel.record.key, "↩", "what Return does")
            XCTAssertEqual(bar.listPanel.record.toolTip, "Record Video (↩)")
            press("\r", .shift, keyCode: 36)
            XCTAssertTrue(overlay.isSelecting, "⇧Return is not Return")
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording)
        XCTAssertEqual(maker.requests.map(\.0), [.area(rect: half, displayID: 1)])
        XCTAssertEqual(maker.requests.first?.1, RecordingOptions())
        await session.discard()

        try await open { press("\u{3}", keyCode: 76) }           // Enter
        XCTAssertEqual(session.state, .recording)
        await session.discard()
        try await open { bar.listPanel.record.performClick(nil) }
        XCTAssertEqual(session.state, .recording)
        await session.discard()

        shortcuts.set(LocalShortcut(key: "g"), for: .startVideo)
        try await open {
            XCTAssertEqual(bar.listPanel.record.toolTip, "Record Video (G)"); XCTAssertEqual(bar.listPanel.record.key, "G")
            pressReturn()
            XCTAssertTrue(overlay.isSelecting, "Return has nothing to do any more")
            press("g")
        }
        XCTAssertEqual(session.state, .recording)
    }

    /// Records a second of what was chosen and answers what it was for.
    private func purpose() async throws -> MediaType? {
        XCTAssertEqual(session.state, .recording)
        try film(seconds: 1)
        await session.stop()
        return purposes.last
    }

    func testOptionReturnStartsAGIF() async throws {
        try await open {
            XCTAssertEqual(bar.listPanel.recordGIF.key, "⌥↩"); XCTAssertEqual(bar.listPanel.recordGIF.toolTip, "Record GIF (⌥↩)")
            press("\r", .option, keyCode: 36)
        }
        XCTAssertEqual(maker.requests.map(\.0), [.area(rect: half, displayID: 1)])
        var purpose = try await purpose()
        XCTAssertEqual(purpose, .gif)
        try await open { bar.listPanel.recordGIF.performClick(nil) }
        purpose = try await self.purpose()
        XCTAssertEqual(purpose, .gif)
        try await record()
        purpose = try await self.purpose()
        XCTAssertEqual(purpose, .video, "it is asked each time")

        shortcuts.set(LocalShortcut(key: "g"), for: .startGIF)
        try await open {
            XCTAssertEqual(bar.listPanel.recordGIF.toolTip, "Record GIF (G)")
            press("\r", .option, keyCode: 36)
            XCTAssertTrue(overlay.isSelecting)
            press("g")
        }
        purpose = try await self.purpose()
        XCTAssertEqual(purpose, .gif)
    }

    func testOptionClickRecordsAGIFOfAWindow() async throws {
        for (modifiers, expected) in [(NSEvent.ModifierFlags.option, MediaType.gif), ([], .video)] {
            try await open {
                let window = try XCTUnwrap(optionsMenu().item(withTitle: "Record a Window"))
                XCTAssertEqual(window.toolTip, "Hold ⌥ and click a window to record a GIF of it."); XCTAssertEqual(window.keyEquivalent, " ")
                overlay.setWindows([w1])
                press(" ", keyCode: 49)
                press("\r", .option, keyCode: 36)
                XCTAssertTrue(overlay.isSelecting, "no window was chosen yet")
                overlay.mouseDown(at: CGPoint(x: 150, y: 250), screenFrame: screen, displayID: 1, modifiers: modifiers)
            }
            XCTAssertEqual(maker.requests.last?.0, .window(w1))
            let purpose = try await purpose()
            XCTAssertEqual(purpose, expected)
        }
    }

    /// A GIF has no sound, so none is listened to.
    func testAGIFIsRecordedWithoutSound() async throws {
        settings.recordComputerAudio = true; settings.recordMicrophone = true; settings.recordAudioInMono = true
        settings.showCursorInRecordings = false; settings.gifFPS = 12
        try await open {
            XCTAssertTrue(grid.microphone.isOn)
            press("\r", .option, keyCode: 36)
        }
        XCTAssertEqual(asked, RecordingOptions(fps: 12, showsCursor: false))
        XCTAssertEqual(microphones.opened.count, 0)
        await session.restart()
        XCTAssertEqual(asked, RecordingOptions(fps: 12, showsCursor: false)); XCTAssertEqual(microphones.opened.count, 0)
        XCTAssertTrue(settings.recordComputerAudio); XCTAssertTrue(settings.recordMicrophone)
    }

    func testOneTrackForTheSoundReachesTheSession() async throws {
        settings.recordComputerAudio = true; settings.recordAudioOnOneTrack = true
        try await open { press("\r", keyCode: 36) }
        XCTAssertEqual(asked?.mergesSound, true)
    }

    func testOptionsReachTheSession() async throws {
        settings.videoFPS = .f24; settings.maxVideoResolution = .p1080; settings.scaleRetinaVideosTo1x = true
        settings.recordComputerAudio = true; settings.recordMicrophone = true; settings.microphoneDeviceID = "usb"; settings.recordAudioInMono = true
        settings.gifFPS = 10
        try await open { pressReturn() }
        XCTAssertEqual(asked, RecordingOptions(fps: 24, maxHeight: 1080, scaleTo1x: true, recordsComputerAudio: true, recordsMicrophone: true,
                                               microphoneID: "usb", isMono: true))
        await session.discard()
        // A GIF has a rate and a size of its own.
        try await open { press("\r", .option, keyCode: 36) }
        XCTAssertEqual(asked, RecordingOptions(fps: 10))
    }

    func testEscLeaves() async throws {
        try await open { key.press() }
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(maker.requests.count, 0)
        XCTAssertEqual(stage.panels.count, 0)
        XCTAssertTrue(settings.lastRecordingSelections.isEmpty)
    }

    func testSpaceTogglesWindowPicking() async throws {
        try await open {
            overlay.setWindows([w1])
            press(" ", keyCode: 49)
            XCTAssertEqual(overlay.mode, .window); XCTAssertFalse(flow.chooser.panels.isShown, "out of the way while picking")
            press(" ", keyCode: 49)
            XCTAssertEqual(overlay.mode, .area); XCTAssertTrue(flow.chooser.panels.isShown)
            try XCTUnwrap(optionsMenu().item(withTitle: "Record a Window") as? ActionMenuItem).fire()
            XCTAssertEqual(overlay.mode, .window, "the options menu does it too")
            overlay.mouseDown(at: CGPoint(x: 150, y: 250), screenFrame: screen, displayID: 1)
        }
        XCTAssertEqual(session.state, .recording)
        XCTAssertEqual(maker.requests.map(\.0), [.window(w1)])
        await session.discard()

        // The key is the user's to choose.
        shortcuts.set(LocalShortcut(key: "w"), for: .selectWindow)
        try await open {
            let view = SelectionView(screenFrame: screen, displayID: 1, controller: overlay)
            view.keyDown(with: keyEvent(" ", keyCode: 49))
            XCTAssertEqual(overlay.mode, .area)
            view.keyDown(with: keyEvent("w"))
            XCTAssertEqual(overlay.mode, .window)
            overlay.cancel()
        }
        // Everywhere else Space does it.
        let task = Task { await overlay.select(mode: .area) }
        for _ in 0..<100 where !overlay.isSelecting { await Task.yield() }
        SelectionView(screenFrame: screen, displayID: 1, controller: overlay).keyDown(with: keyEvent(" ", keyCode: 49))
        XCTAssertEqual(overlay.mode, .window)
        overlay.cancel()
        _ = await task.value
    }

    func testTheSizeFieldsSetTheArea() async throws {
        try await open {
            let panel = bar.optionsPanel.sizeControls
            panel.width.field.stringValue = "200"; panel.width.commit()
            panel.height.field.stringValue = "100"; panel.height.commit()
            pressReturn()
        }
        guard case .area(let rect, 1)? = maker.requests.first?.0 else { return XCTFail("\(maker.requests)") }
        XCTAssertEqual(rect.size, CGSize(width: 200, height: 100))
    }

    func testATypedSizeIsAppliedBeforeTheRecordingStarts() async throws {
        try await open {
            XCTAssertTrue(grid.canBecomeKey, "the fields are typed in")
            XCTAssertTrue(grid.makeFirstResponder(grid.sizeControls.width.field))
            XCTAssertTrue(grid.sizeControls.width.isEditing)
            let editor = try XCTUnwrap(grid.firstResponder as? NSTextView)
            editor.string = "640"
            bar.listPanel.record.performClick(nil)
        }
        guard case .area(let rect, 1)? = maker.requests.first?.0 else { return XCTFail("\(maker.requests)") }
        XCTAssertEqual(rect.width, 640); XCTAssertEqual(rect.height, half.height)
        XCTAssertEqual(purposes, [], "still recording"); XCTAssertEqual(session.state, .recording)
    }

    func testSpaceStillPicksAWindowAndComesBack() async throws {
        try await open {
            overlay.setWindows([w1])
            let frames = bar.panels.map(\.frame)
            XCTAssertEqual(overlay.panelFrames(), frames)
            press(" ", keyCode: 49)
            XCTAssertEqual(overlay.mode, .window)
            XCTAssertFalse(flow.chooser.panels.isShown, "both out of the way while picking"); XCTAssertEqual(overlay.panelFrames(), [])
            press(" ", keyCode: 49)
            XCTAssertEqual(overlay.mode, .area)
            XCTAssertTrue(flow.chooser.panels.isShown); XCTAssertEqual(overlay.panelFrames(), frames, "back where they were")
            press(" ", keyCode: 49)
            overlay.mouseDown(at: CGPoint(x: 150, y: 250), screenFrame: screen, displayID: 1)
        }
        XCTAssertEqual(maker.requests.map(\.0), [.window(w1)])
    }

    func testRecordingSelectionIsRememberedSeparately() async throws {
        let mine = CGRect(x: 100, y: 100, width: 300, height: 200), shot = CGRect(x: 10, y: 10, width: 50, height: 50)
        LastSelectionStore(settings: settings, displays: displays).remember(shot, display: 1)
        try await record(mine)
        XCTAssertEqual(settings.previousArea?.globalRect, shot, "Capture Previous Area is about screenshots")
        XCTAssertEqual(settings.lastRecordingSelections.map(\.globalRect), [mine])
        await session.discard()

        try await open { XCTAssertEqual(overlay.adjusted?.rect, half, "off: from the middle each time"); overlay.cancel() }
        settings.rememberRecordingSelection = true
        try await open { XCTAssertEqual(overlay.adjusted?.rect, mine); overlay.cancel() }
        let task = Task { await coordinator.startAllInOne() }
        for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
        XCTAssertEqual(overlay.adjusted?.rect, shot)
        overlay.cancel()
        await task.value
        let again = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertTrue(again.rememberRecordingSelection); XCTAssertEqual(again.lastRecordingSelections, settings.lastRecordingSelections)
    }

    func testRecordingSettingsHaveTheirDefaults() {
        XCTAssertTrue(settings.showRecordingControls); XCTAssertTrue(settings.dimScreenWhileRecording)
        XCTAssertFalse(settings.showRecordingTimeInMenuBar); XCTAssertFalse(settings.rememberRecordingSelection)
        XCTAssertFalse(settings.showRecordingCountdown)
        XCTAssertFalse(settings.recordComputerAudio); XCTAssertFalse(settings.recordMicrophone)
        XCTAssertNil(settings.microphoneDeviceID); XCTAssertFalse(settings.recordAudioInMono)
    }

    // MARK: Sound

    private var bar: RecordBar { flow.chooser.bar }
    private var grid: RecordOptionsPanel { bar.optionsPanel }
    private func optionsMenu() -> NSMenu { grid.options.menu() }
    /// The options menu's submenu `title`: Microphone or Camera.
    private func devices(_ title: String) -> NSMenu { optionsMenu().item(withTitle: title)?.submenu ?? NSMenu() }
    /// What the last recording was started with.
    private var asked: RecordingOptions? { maker.requests.last?.1 }

    private func settle() async { for _ in 0..<50 { await Task.yield() } }

    func testTheSoundsAreChosenInTheRecordBar() async throws {
        try await open {
            XCTAssertFalse(grid.computerAudio.isOn); XCTAssertFalse(grid.microphone.isOn)
            grid.computerAudio.performClick(nil)
            grid.microphone.performClick(nil)
            await settle()
            XCTAssertTrue(grid.computerAudio.isOn); XCTAssertTrue(grid.microphone.isOn)
            pressReturn()
        }
        XCTAssertEqual(asked, RecordingOptions(recordsComputerAudio: true, recordsMicrophone: true))
        XCTAssertEqual(microphones.opened.map(\.isRunning), [true]); XCTAssertEqual(microphones.requests, 0, "allowed already")
        await session.discard()

        // As they were left, for the next recording and the next launch.
        let again = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        XCTAssertTrue(again.recordComputerAudio); XCTAssertTrue(again.recordMicrophone)
        settings.recordAudioInMono = true
        try await open {
            XCTAssertTrue(grid.computerAudio.isOn); XCTAssertTrue(grid.microphone.isOn)
            grid.computerAudio.performClick(nil)
            XCTAssertFalse(grid.computerAudio.isOn)
            pressReturn()
        }
        XCTAssertEqual(asked, RecordingOptions(recordsMicrophone: true, isMono: true))
        await session.discard()
        try await open {
            grid.microphone.performClick(nil)
            await settle()
            XCTAssertFalse(grid.microphone.isOn)
            pressReturn()
        }
        XCTAssertEqual(asked, RecordingOptions(isMono: true))
        XCTAssertEqual(notices.shown.count, 0)
    }

    func testTheMicrophoneIsAskedForWhenItIsTurnedOn() async throws {
        microphones.status = .notDetermined
        capturer.windowList = [w1]
        var asking = 0
        microphones.whileAsking = { [unowned self] in
            asking += 1
            // The question is the system's, and nothing of ours covers it.
            XCTAssertFalse(flow.chooser.panels.isShown); XCTAssertTrue(overlay.isAside); XCTAssertFalse(key.isEnabled, "Esc is not ours")
            XCTAssertTrue(overlay.isAdjusting, "the choice is not over")
            await coordinator.start(.fullscreen)
            XCTAssertEqual(capturer.calls.count, 0)
        }
        try await open {
            XCTAssertEqual(microphones.requests, 0, "not before")
            let area = overlay.adjusted?.rect
            grid.microphone.performClick(nil)
            for _ in 0..<1000 where !grid.microphone.isOn { await Task.yield() }
            XCTAssertEqual(asking, 1)
            XCTAssertTrue(grid.microphone.isOn); XCTAssertTrue(settings.recordMicrophone)
            XCTAssertTrue(flow.chooser.panels.isShown); XCTAssertFalse(overlay.isAside); XCTAssertTrue(key.isEnabled)
            XCTAssertEqual(overlay.adjusted?.rect, area, "as it was")
            press(" ", keyCode: 49)
            overlay.mouseDown(at: CGPoint(x: 150, y: 250), screenFrame: screen, displayID: 1)    // the windows are still known
        }
        XCTAssertEqual(maker.requests.last?.0, .window(w1)); XCTAssertEqual(asked, RecordingOptions(recordsMicrophone: true))
        XCTAssertEqual(notices.shown.count, 0)
    }

    func testMicrophoneRefusedTurnsTheToggleOffAndStillRecords() async throws {
        microphones.status = .notDetermined; microphones.answer = false
        try await open {
            grid.microphone.performClick(nil)
            for _ in 0..<1000 where notices.shown.isEmpty { await Task.yield() }
            XCTAssertFalse(grid.microphone.isOn); XCTAssertFalse(settings.recordMicrophone)
            XCTAssertTrue(flow.chooser.panels.isShown, "the choice goes on")
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording)
        XCTAssertEqual(asked, RecordingOptions()); XCTAssertEqual(microphones.opened.count, 0)
        let notice = try XCTUnwrap(notices.shown.first)
        XCTAssertEqual(notices.shown.count, 1)
        XCTAssertEqual(notice.detail.filter { $0 == "." }.count, 1, "one sentence: \(notice.detail)")
        XCTAssertEqual(notice.action?.title, "Open Settings")
        XCTAssertEqual(settingsOpened, [])
        notice.action?.run()
        XCTAssertEqual(settingsOpened, [.microphone])
        XCTAssertEqual(session.state, .recording, "it goes on")
    }

    func testMicrophoneIsNotAskedAgainInTheSameSession() async throws {
        microphones.status = .notDetermined; microphones.answer = false; microphones.remembersRefusal = false
        for time in 1...2 {
            try await open {
                for click in 1...2 {
                    grid.microphone.performClick(nil)
                    for _ in 0..<1000 where notices.shown.count < (time - 1) * 2 + click { await Task.yield() }
                    XCTAssertFalse(grid.microphone.isOn)
                }
                overlay.cancel()
            }
        }
        XCTAssertEqual(microphones.requests, 1); XCTAssertEqual(notices.shown.count, 4, "but each click has its answer")
        // Allowed in System Settings: a click is enough.
        microphones.status = .authorized
        try await open {
            grid.microphone.performClick(nil)
            await settle()
            XCTAssertTrue(grid.microphone.isOn)
            overlay.cancel()
        }
        XCTAssertEqual(microphones.requests, 1); XCTAssertEqual(notices.shown.count, 4)
    }

    func testTheSettingsAreNotCoveredByTheOverlay() async throws {
        microphones.status = .denied
        try await open {
            grid.microphone.performClick(nil)
            for _ in 0..<1000 where notices.shown.isEmpty { await Task.yield() }
            notices.shown.first?.action?.run()
            XCTAssertFalse(overlay.isSelecting)
        }
        XCTAssertEqual(settingsOpened, [.microphone]); XCTAssertEqual(session.state, .idle); XCTAssertEqual(microphones.requests, 0)
    }

    func testAPermissionTakenAwayTurnsTheMicrophoneOff() async throws {
        for status in [AVAuthorizationStatus.denied, .notDetermined] {
            settings.recordMicrophone = true
            microphones.status = status
            let before = notices.shown.count
            try await open {
                XCTAssertFalse(grid.microphone.isOn)
                XCTAssertEqual(notices.shown.count, before + 1, "or a voice would be missing without a word")
                XCTAssertEqual(notices.shown.last?.action?.title, status == .denied ? "Open Settings" : nil, "the app is listed there once it has asked")
                pressReturn()
            }
            XCTAssertEqual(asked, RecordingOptions()); XCTAssertFalse(settings.recordMicrophone)
            XCTAssertEqual(microphones.requests, 0, "asked only when it is turned on")
            await session.discard()
        }
    }

    func testTheMicrophoneMenu() async throws {
        try await open {
            var menu = devices("Microphone")
            XCTAssertEqual(menu.items.map(\.title), ["System Default", "", "Built-in Microphone", "USB Microphone"])
            XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["System Default"])
            (menu.items.last as? ActionMenuItem)?.fire()
            await settle()
            XCTAssertEqual(settings.microphoneDeviceID, "usb")
            XCTAssertTrue(grid.microphone.isOn, "choosing one turns it on")
            menu = devices("Microphone")
            XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["USB Microphone"])
            pressReturn()
        }
        XCTAssertEqual(microphones.opened.last?.deviceID, "usb")
        await session.discard()
        // Unplugged: the system's choice is what will be used.
        microphones.connected.removeLast()
        XCTAssertEqual(devices("Microphone").items.filter { $0.state == .on }.map(\.title), ["System Default"])
        microphones.connected = []
        XCTAssertEqual(devices("Microphone").items.map(\.title), ["No Microphone Connected"])
        XCTAssertEqual(devices("Microphone").items.map(\.isEnabled), [false])
    }

    // MARK: Countdown

    func testCountdownRunsOnlyWhenEnabledAndCanBeCancelled() async throws {
        try await record()
        XCTAssertFalse(timerKey.enableCount > 0, "no countdown unless it is on")
        await session.discard()
        settings.showRecordingCountdown = true

        try await open {
            pressReturn()
            for _ in 0..<200 where !seconds.isRunning { await Task.yield() }
            XCTAssertTrue(seconds.isRunning)
            XCTAssertEqual(stage.dims.count, 2, "what will be recorded shows already"); XCTAssertNil(stage.controls)
            seconds.advance(2)
            await Task.yield()
            XCTAssertEqual(maker.requests.count, 1, "not yet")
            seconds.advance()
        }
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(maker.requests.count, 2)
        await session.discard()

        for cancel in [{ self.timerKey.press() }, { XCTAssertTrue(self.flow.stopIfRunning()) }] {
            try await open {
                pressReturn()
                for _ in 0..<200 where !seconds.isRunning { await Task.yield() }
                cancel()
            }
            XCTAssertEqual(session.state, .idle); XCTAssertEqual(maker.requests.count, 2)
            XCTAssertEqual(stage.panels.count, 0); XCTAssertFalse(timerKey.isEnabled)
        }
        XCTAssertFalse(flow.stopIfRunning(), "nothing to stop")
    }

    // MARK: On the screen meanwhile

    func testEverythingButTheAreaIsDimmed() async throws {
        try await record()
        XCTAssertEqual(stage.dims.map(\.frame), screens.map(\.frame), "every display")
        for dim in stage.dims {
            XCTAssertEqual(dim.hole, half)
            XCTAssertTrue(dim.ignoresMouseEvents, "clicks go through")
            XCTAssertLessThan(dim.level.rawValue, CapturePanel.usualLevel.rawValue, "under the controls")
        }
        await session.stop()
        XCTAssertEqual(stage.panels.count, 0)

        settings.dimScreenWhileRecording = false
        try await record()
        XCTAssertEqual(stage.dims.count, 0); XCTAssertNotNil(stage.controls)
    }

    func testNoDimmingForAFullDisplayRecording() async throws {
        try await record(screen)
        XCTAssertEqual(maker.requests.map(\.0), [.display(1)], "the whole display, not an area as large")
        XCTAssertEqual(stage.dims.count, 0)
        XCTAssertEqual(stage.controls.map { screens[1].visibleFrame.contains($0.frame) }, true, "where it is not in the way")
        screens.removeLast()
        stage.screensChanged()
        XCTAssertEqual(stage.controls.map { screen.contains($0.frame) }, true)
    }

    func testAWindowIsLeftClear() async throws {
        try await open {
            overlay.setWindows([w1])
            press(" ", keyCode: 49)
            overlay.mouseDown(at: CGPoint(x: 150, y: 250), screenFrame: screen, displayID: 1)
        }
        XCTAssertEqual(stage.dims.map(\.hole), [w1.frame, w1.frame])
        XCTAssertEqual(try XCTUnwrap(stage.controls).frame.midX, w1.frame.midX, accuracy: 0.5); XCTAssertEqual(stage.controls?.frame.maxY, w1.frame.minY - ChromeDrawing.recordingControlsGap)
    }

    private func recordWindow() async throws {
        try await open {
            overlay.setWindows([w1])
            press(" ", keyCode: 49)
            overlay.mouseDown(at: CGPoint(x: 150, y: 250), screenFrame: screen, displayID: 1)
        }
        XCTAssertEqual(session.state, .recording)
    }

    func testTheDimmingAndTheControlsFollowTheWindow() async throws {
        try await recordWindow()
        let dims = stage.dims, controls = try XCTUnwrap(stage.controls)
        func assertRound(_ frame: CGRect, line: UInt = #line) {
            XCTAssertEqual(stage.dims.map(\.hole), [frame, frame], line: line)
            XCTAssertEqual(controls.frame.midX, frame.midX, accuracy: 0.5, line: line); XCTAssertEqual(controls.frame.maxY, frame.minY - ChromeDrawing.recordingControlsGap, line: line)
        }
        let moved = CGRect(x: 700, y: 400, width: 400, height: 300), larger = CGRect(x: 500, y: 300, width: 700, height: 450)
        for frame in [moved, larger] {
            windowFrames[w1.id] = frame
            beat.advance()
            assertRound(frame)
        }
        XCTAssertTrue(zip(dims, stage.dims).allSatisfy { $0 === $1 }, "the same panels: nothing flashes")

        // Paused, it follows too.
        session.togglePause()
        windowFrames[w1.id] = moved
        beat.advance()
        assertRound(moved)

        // On the other display, that one's free part counts: no room below here.
        let there = CGRect(x: 1540, y: 20, width: 400, height: 300)
        windowFrames[w1.id] = there
        beat.advance()
        XCTAssertEqual(stage.dims.map(\.hole), [there, there])
        XCTAssertEqual(controls.frame.minY, there.maxY + ChromeDrawing.recordingControlsGap); XCTAssertEqual(controls.frame.midX, there.midX, accuracy: 0.5)

        // Minimised or hidden, they wait where it was.
        let before = controls.frame
        windowFrames = [:]
        beat.advance()
        XCTAssertEqual(stage.dims.map(\.hole), [there, there]); XCTAssertEqual(controls.frame, before)
        windowFrames[w1.id] = moved
        beat.advance()
        assertRound(moved)
    }

    func testAWindowThatStaysMovesNothing() async throws {
        try await recordWindow()
        let controls = try XCTUnwrap(stage.controls)
        // Put somewhere else, they would be brought back by placing them again.
        controls.setFrameOrigin(CGPoint(x: 1, y: 2))
        for _ in 0..<5 { beat.advance() }
        XCTAssertGreaterThan(looks, 0)
        XCTAssertEqual(controls.frame.origin, CGPoint(x: 1, y: 2))
        windowFrames[w1.id] = w1.frame.offsetBy(dx: 1, dy: 0)
        beat.advance()
        XCTAssertNotEqual(controls.frame.origin, CGPoint(x: 1, y: 2))
    }

    func testAnAreaFollowsNothing() async throws {
        try await record()
        let holes = stage.dims.map(\.hole), frame = stage.controls?.frame
        windowFrames[w1.id] = CGRect(x: 700, y: 400, width: 400, height: 300)
        for _ in 0..<3 { beat.advance() }
        XCTAssertEqual(looks, 0)
        XCTAssertEqual(stage.dims.map(\.hole), holes); XCTAssertEqual(stage.controls?.frame, frame)
    }

    // MARK: In the picture

    private var inPicture: InPicture { flow.inPicture }

    func testTheCursorIsInTheMovieUnlessItIsTurnedOff() async throws {
        try await record()
        XCTAssertEqual(asked?.showsCursor, true)
        await session.discard()
        try await open {
            XCTAssertEqual(optionsMenu().item(withTitle: "Show Cursor")?.state, .on)
            try XCTUnwrap(optionsMenu().item(withTitle: "Show Cursor") as? ActionMenuItem).fire()
            XCTAssertEqual(optionsMenu().item(withTitle: "Show Cursor")?.state, .off); XCTAssertFalse(settings.showCursorInRecordings)
            pressReturn()
        }
        XCTAssertEqual(asked, RecordingOptions(showsCursor: false))
    }

    func testClicksKeysAndTheCameraAreInThePicture() async throws {
        try await open {
            for toggle in [grid.clicks, grid.keystrokes, grid.camera] {
                XCTAssertFalse(toggle.isOn)
                toggle.performClick(nil)
                await settle()
                XCTAssertTrue(toggle.isOn)
            }
            XCTAssertEqual(cameras.requests, 0, "allowed already"); XCTAssertEqual(keys.requests, 0)
            XCTAssertTrue(inPicture.panels.isEmpty, "not before it records")
            maker.whileMaking = { [unowned self] in
                XCTAssertEqual(inPicture.panels.count, 3, "up before the stream looks for them")
                XCTAssertEqual(cameras.opened.map(\.isRunning), [true], "and the camera sees something")
            }
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(inPicture.panels.count, 3)
        for panel in inPicture.panels {
            XCTAssertTrue(CaptureVisibility.appearsInCaptures(panel)); XCTAssertTrue(half.contains(panel.frame), "\(panel.frame)")
        }
        clicks.onClick?(CGPoint(x: half.minX + 10, y: half.minY + 20))
        clicks.onClick?(CGPoint(x: 1, y: 1))
        XCTAssertEqual(inPicture.rings?.rings.map(\.position), [CGPoint(x: 10, y: 20)])
        keys.onKey?(KeyPress(keyCode: 0, characters: "a", modifiers: []))
        XCTAssertNil(inPicture.keystrokes?.text)
        keys.onKey?(KeyPress(keyCode: 21, characters: "4", modifiers: [.command, .shift]))
        XCTAssertEqual(inPicture.keystrokes?.text, "⌘⇧4")

        await session.stop()
        await settle()
        XCTAssertTrue(inPicture.panels.isEmpty); XCTAssertNil(clicks.onClick); XCTAssertNil(keys.onKey)
        XCTAssertEqual(cameras.opened.map(\.isRunning), [false]); XCTAssertEqual(notices.shown.count, 0)
        // As they were left.
        try await open {
            XCTAssertTrue(grid.clicks.isOn); XCTAssertTrue(grid.keystrokes.isOn); XCTAssertTrue(grid.camera.isOn)
            overlay.cancel()
        }
        XCTAssertTrue(inPicture.panels.isEmpty); XCTAssertEqual(cameras.opened.count, 1)
    }

    func testNothingIsPutInThePictureUnlessItIsOn() async throws {
        try await record()
        XCTAssertTrue(inPicture.panels.isEmpty); XCTAssertNil(clicks.onClick); XCTAssertNil(keys.onKey); XCTAssertEqual(cameras.opened.count, 0)
        flow.toggleCameraFullscreen()
    }

    func testTheyStayThroughARestart() async throws {
        (settings.highlightClicks, settings.showKeystrokes, settings.showCamera) = (true, true, true)
        try await record()
        let before = inPicture.panels
        inPicture.camera?.drag(to: CGPoint(x: 400, y: 300))
        maker.whileMaking = { [unowned self] in XCTAssertEqual(inPicture.panels.count, 3) }
        await session.restart()
        XCTAssertEqual(maker.requests.count, 2); XCTAssertEqual(session.state, .recording)
        XCTAssertEqual(before.count, 3); XCTAssertTrue(zip(before, inPicture.panels).allSatisfy { $0 === $1 })
        XCTAssertEqual(inPicture.camera?.frame.origin, CGPoint(x: 400, y: 300)); XCTAssertEqual(cameras.opened.map(\.isRunning), [true])
        XCTAssertNotNil(clicks.onClick); XCTAssertNotNil(keys.onKey)
        await session.discard()
        XCTAssertTrue(inPicture.panels.isEmpty)
    }

    func testAWindowIsRecordedWithThemToo() async throws {
        try await recordWindow()
        XCTAssertEqual(asked?.includesOverlays, false, "nothing to put over it")
        await session.discard()
        (settings.highlightClicks, settings.showCamera, settings.hideNotificationsInRecordings) = (true, true, true)
        try await recordWindow()
        XCTAssertEqual(inPicture.panels.count, 2)
        XCTAssertEqual(asked?.includesOverlays, true)
        XCTAssertEqual(asked?.hidesNotifications, true)
        XCTAssertEqual(notices.shown.count, 0)
    }

    func testCameraRefusedTurnsItOff() async throws {
        cameras.status = .notDetermined; cameras.answer = false
        try await open {
            grid.camera.performClick(nil)
            for _ in 0..<1000 where notices.shown.isEmpty { await Task.yield() }
            XCTAssertFalse(grid.camera.isOn); XCTAssertFalse(settings.showCamera)
            XCTAssertTrue(flow.chooser.panels.isShown, "the choice goes on")
            grid.camera.performClick(nil)
            for _ in 0..<1000 where notices.shown.count < 2 { await Task.yield() }
            pressReturn()
        }
        XCTAssertEqual(cameras.requests, 1, "asked once")
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(cameras.opened.count, 0); XCTAssertTrue(inPicture.panels.isEmpty)
        let notice = try XCTUnwrap(notices.shown.first)
        XCTAssertEqual(notice.detail.filter { $0 == "." }.count, 1, "one sentence: \(notice.detail)")
        notice.action?.run()
        XCTAssertEqual(settingsOpened, [.camera])
        await session.discard()

        // Taken away later: off, with a word.
        settings.showCamera = true
        try await open {
            XCTAssertFalse(grid.camera.isOn); XCTAssertEqual(notices.shown.count, 3)
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(cameras.opened.count, 0)
    }

    func testKeystrokesNeedInputMonitoring() async throws {
        keys.isGranted = false
        try await open {
            grid.keystrokes.performClick(nil)
            await settle()
            XCTAssertFalse(grid.keystrokes.isOn); XCTAssertFalse(settings.showKeystrokes)
            XCTAssertEqual(keys.requests, 0, "answered before: the system would show nothing")
            XCTAssertTrue(flow.chooser.panels.isShown, "the choice goes on")
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording); XCTAssertNil(keys.onKey); XCTAssertTrue(inPicture.panels.isEmpty)
        let notice = try XCTUnwrap(notices.shown.first)
        XCTAssertEqual(notices.shown.count, 1); XCTAssertEqual(notice.detail.filter { $0 == "." }.count, 1, notice.detail)
        notice.action?.run()
        XCTAssertEqual(settingsOpened, [.inputMonitoring])
        await session.discard()

        // Taken away later: off, with a word.
        settings.showKeystrokes = true
        try await open {
            XCTAssertFalse(grid.keystrokes.isOn); XCTAssertEqual(notices.shown.count, 2)
            pressReturn()
        }
        XCTAssertEqual(session.state, .recording); XCTAssertNil(keys.onKey); XCTAssertEqual(keys.requests, 0)
    }

    func testTheQuestionAboutTheKeyboardIsNotCovered() async throws {
        (keys.isGranted, keys.isUndecided) = (false, true)
        keys.whileAsking = { [unowned self] in
            XCTAssertFalse(flow.chooser.panels.isShown); XCTAssertTrue(overlay.isAside)
        }
        // The request comes back before the user has answered, so the choice
        // ends: the question is still on the screen.
        try await open {
            grid.keystrokes.performClick(nil)
            for _ in 0..<1000 where overlay.isSelecting { await Task.yield() }
            XCTAssertFalse(overlay.isSelecting)
        }
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(keys.requests, 1); XCTAssertFalse(settings.showKeystrokes)
        XCTAssertEqual(notices.shown.count, 1); XCTAssertNil(notices.shown.first?.action, "the question has a button for it")
        // Never twice, whatever the system says about it.
        try await open {
            grid.keystrokes.performClick(nil)
            await settle()
            XCTAssertTrue(flow.chooser.panels.isShown); XCTAssertFalse(grid.keystrokes.isOn)
            overlay.cancel()
        }
        XCTAssertEqual(keys.requests, 1); XCTAssertEqual(notices.shown.count, 2)
        // Allowed meanwhile: a click is enough.
        (keys.isGranted, keys.isUndecided) = (true, false)
        try await open {
            grid.keystrokes.performClick(nil)
            await settle()
            XCTAssertTrue(grid.keystrokes.isOn)
            pressReturn()
        }
        XCTAssertNotNil(keys.onKey); XCTAssertEqual(notices.shown.count, 2)
    }

    func testAKeyboardThatCannotBeHeardYetIsSaid() async throws {
        settings.showKeystrokes = true; keys.starts = false
        try await record()
        XCTAssertEqual(session.state, .recording); XCTAssertTrue(inPicture.panels.isEmpty)
        XCTAssertEqual(notices.shown.count, 1)
    }

    func testACameraThatFailsIsLeftOut() async throws {
        struct Broken: LocalizedError { var errorDescription: String? { "It is in use." } }
        settings.showCamera = true; settings.highlightClicks = true
        cameras.startError = Broken()
        try await record()
        XCTAssertEqual(inPicture.panels.count, 1, "the rings are there"); XCTAssertNil(inPicture.camera)
        XCTAssertEqual(notices.shown.count, 1); XCTAssertEqual(notices.shown.first?.detail.contains("It is in use."), true)
        await session.discard()

        // Unplugged while it records.
        cameras.startError = nil
        try await record()
        XCTAssertNotNil(inPicture.camera)
        cameras.opened.last?.onLost()
        for _ in 0..<1000 where inPicture.camera != nil { await Task.yield() }
        XCTAssertNil(inPicture.camera); XCTAssertEqual(session.state, .recording); XCTAssertEqual(notices.shown.count, 2)
        XCTAssertNotNil(inPicture.rings)
    }

    func testARecordingCanBeCalledOffWhileTheCameraStarts() async throws {
        settings.showCamera = true
        cameras.whileStarting = { [unowned self] in
            XCTAssertNotNil(inPicture.camera); XCTAssertEqual(maker.requests.count, 0)
            XCTAssertTrue(flow.stopIfRunning())
        }
        try await open { pressReturn() }
        await settle()
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(maker.requests.count, 0)
        XCTAssertTrue(inPicture.panels.isEmpty); XCTAssertEqual(stage.panels.count, 0); XCTAssertEqual(cameras.opened.map(\.isRunning), [false])
        XCTAssertFalse(flow.stopIfRunning())
        cameras.whileStarting = nil
        try await record()
        XCTAssertNotNil(inPicture.camera)
    }

    func testTheCameraIsUpDuringTheCountdown() async throws {
        settings.showCamera = true; settings.showRecordingCountdown = true
        for finishes in [false, true] {
            try await open {
                pressReturn()
                for _ in 0..<200 where !seconds.isRunning { await Task.yield() }
                XCTAssertNotNil(inPicture.camera, "to get into place")
                if finishes { seconds.advance(3) } else { timerKey.press() }
            }
            await settle()
            XCTAssertEqual(session.state, finishes ? .recording : .idle); XCTAssertEqual(inPicture.camera != nil, finishes)
            XCTAssertEqual(cameras.opened.last?.isRunning, finishes)
        }
    }

    func testTheCameraMenu() async throws {
        try await open {
            var menu = devices("Camera")
            XCTAssertEqual(menu.items.map(\.title), ["System Default", "", "Built-in Camera", "USB Camera", "", "Size", "Small", "Medium", "Large",
                                                     "", "Shape", "Circle", "Square", "Wide (16:9)"])
            XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["System Default", "Medium", "Circle"])
            (menu.items.first { $0.title == "Large" } as? ActionMenuItem)?.fire()
            XCTAssertEqual(settings.cameraSize, .large); XCTAssertFalse(grid.camera.isOn)
            (menu.items[3] as? ActionMenuItem)?.fire()
            await settle()
            XCTAssertEqual(settings.cameraDeviceID, "usb"); XCTAssertTrue(grid.camera.isOn, "choosing one turns it on")
            menu = devices("Camera")
            XCTAssertEqual(menu.items.filter { $0.state == .on }.map(\.title), ["USB Camera", "Large", "Circle"])
            pressReturn()
        }
        XCTAssertEqual(cameras.opened.last?.deviceID, "usb"); XCTAssertEqual(inPicture.camera?.frame.width, CameraSize.large.side)
        cameras.connected = []
        XCTAssertEqual(devices("Camera").items.first?.title, "No Camera Connected"); XCTAssertEqual(devices("Camera").items.first?.isEnabled, false)
    }

    func testTheCameraFillsThePictureAndGoesBack() async throws {
        settings.showCamera = true
        try await record()
        let round = try XCTUnwrap(inPicture.camera?.frame)
        flow.toggleCameraFullscreen()
        XCTAssertEqual(inPicture.camera?.frame, half)
        flow.toggleCameraFullscreen()
        XCTAssertEqual(inPicture.camera?.frame, round)
    }

    func testTheyGoWithTheirDisplay() async throws {
        (settings.highlightClicks, settings.showCamera, settings.dimScreenWhileRecording, settings.showRecordingControls) = (true, true, false, false)
        try await record()
        let camera = try XCTUnwrap(inPicture.camera?.frame)
        XCTAssertTrue(stage.panels.isEmpty, "with nothing else on the screen either")
        screens[0] = StageScreen(id: 1, frame: screen.offsetBy(dx: 0, dy: 600), visibleFrame: screen.offsetBy(dx: 0, dy: 600))
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await settle()
        XCTAssertEqual(inPicture.rings?.frame, half.offsetBy(dx: 0, dy: 600)); XCTAssertEqual(inPicture.camera?.frame, camera.offsetBy(dx: 0, dy: 600))
    }

    func testControlsAndDimmingAreExcludedFromTheFilter() async throws {
        let countdown = SelfTimerController(ticker: seconds, cancelKey: timerKey, displays: displays)
        let notice = NoticeController(screen: { [screen] in screen }, after: { _, _ in })
        notice.show(Notice(title: "a", detail: "b", role: .record))
        try await record()
        let ours: [NSWindow] = stage.panels + flow.chooser.bar.panels + [countdown.countdown, countdown.dim]
            + [try XCTUnwrap(notice.panel)]
        XCTAssertEqual(stage.panels.count, 3, "two dimmed displays and the controls")
        for window in ours {
            XCTAssertFalse(CaptureVisibility.appearsInCaptures(window), "\(type(of: window))")
            // Only what has the size fields takes the keyboard, for typing.
            XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel)); XCTAssertFalse(window.canBecomeKey && !(window is RecordOptionsPanel))
        }
        let listed = ours.indices.map { ListedWindow(id: CGWindowID($0 + 1), owner: "me", layer: 1000) }
        let kept = Set(zip(ours, listed).filter { CaptureVisibility.appearsInCaptures($0.0) }.map(\.1.id))
        let others = [ListedWindow(id: 99, owner: "other", layer: 0)]
        for left in [CaptureExclusions(recording: listed + others, ownApp: "me", keptOwn: kept, hidesDesktopIcons: true),
                     CaptureExclusions(windows: listed + others, ownApp: "me", keptOwn: kept, hidesDesktopIcons: true)] {
            XCTAssertEqual(left.remaining(of: listed + others), others)
        }
    }

    func testTheControlsDoWhatTheySay() async throws {
        try await record()
        var controls = try XCTUnwrap(stage.controls)
        XCTAssertEqual(controls.buttons.count, RecordingControl.allCases.count)
        XCTAssertTrue(controls.allowsToolTipsWhenApplicationIsInactive)
        XCTAssertEqual(controls.time, "0:00")
        try film(seconds: 65.5)
        XCTAssertEqual(controls.time, "1:05")

        controls.buttons[.pause]?.performClick()
        XCTAssertEqual(session.state, .paused); XCTAssertEqual(controls.buttons[.pause]?.body.toolTip, "Resume")
        controls.buttons[.pause]?.performClick()
        XCTAssertEqual(session.state, .recording); XCTAssertEqual(controls.buttons[.pause]?.body.toolTip, "Pause")

        controls.buttons[.restart]?.performClick()
        for _ in 0..<3000 where maker.sources.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        try await until(.recording)
        XCTAssertTrue(stage.controls === controls, "they stay up through a restart"); XCTAssertEqual(controls.time, "0:00")
        XCTAssertEqual(stage.dims.count, 2)

        controls.buttons[.discard]?.performClick()
        try await until(.idle)
        XCTAssertEqual(finished.count, 0); XCTAssertEqual(stage.panels.count, 0)

        try await record()
        try film(seconds: 1)
        controls = try XCTUnwrap(stage.controls)
        controls.buttons[.stop]?.performClick()
        try await until(.idle)
        XCTAssertEqual(finished.count, 1); XCTAssertEqual(stage.panels.count, 0)
    }

    func testStopAndDiscardWorkDuringARestart() async throws {
        for control in [RecordingControl.stop, .discard] {
            let gate = Gate()
            try await record()
            try film(seconds: 1)
            maker.sources.last?.whileStopping = { await gate.wait() }
            let controls = try XCTUnwrap(stage.controls)
            controls.buttons[.restart]?.performClick()
            for _ in 0..<1000 where session.state != .starting { await Task.yield() }
            XCTAssertEqual(RecordingControl.allCases.filter { controls.buttons[$0]?.isEnabled == true }, [.stop, .discard])
            controls.buttons[control]?.performClick()
            for _ in 0..<20 { await Task.yield() }
            await gate.open()
            try await until(.idle)
            XCTAssertEqual(stage.panels.count, 0); XCTAssertFalse(maker.sources.contains { $0.isRunning })
            XCTAssertEqual(finished.count, 0)
            await session.discard()
        }
    }

    func testControlsCanBeOff() async throws {
        settings.showRecordingControls = false
        try await record()
        XCTAssertNil(stage.controls); XCTAssertEqual(stage.dims.count, 2)
    }

    func testARecordingThatCannotStartLeavesNothingOnTheScreen() async throws {
        var notices: [String] = []
        session.onNotice = { notices.append($0) }
        maker.error = CaptureError.windowNotFound
        try await open { pressReturn() }
        XCTAssertEqual(session.state, .idle); XCTAssertEqual(notices.count, 1); XCTAssertEqual(stage.panels.count, 0)
    }

    // MARK: Beside other captures

    func testCapturesWaitForTheChoiceAndNotForTheRecording() async throws {
        try await open {
            await coordinator.start(.fullscreen)
            XCTAssertEqual(capturer.calls.count, 0, "one thing at a time")
            pressReturn()
        }
        await coordinator.start(.fullscreen)
        XCTAssertEqual(capturer.calls.count, 1, "a screenshot while recording")
        XCTAssertEqual(session.state, .recording)
    }

    func testAllInOneRecordingButtonUsesTheSelection() async throws {
        let chosen = CGRect(x: 50, y: 60, width: 400, height: 300)
        for ask in [{ self.press("r") }, { self.allInOne.modePanel.button(for: .recording)?.performClick(nil) }] {
            let task = Task { await coordinator.startAllInOne() }
            for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
            overlay.updateAdjusted { $0.beginAdjusting(chosen, in: screen) }
            ask()
            for _ in 0..<1000 where !flow.chooser.panels.isShown { await Task.yield() }
            guard flow.chooser.panels.isShown else { overlay.cancel(); return XCTFail("the record bar did not come") }
            XCTAssertFalse(allInOne.showsPanels)
            XCTAssertEqual(overlay.adjusted?.rect, chosen)
            pressReturn()
            await task.value
            XCTAssertEqual(session.state, .recording)
            XCTAssertEqual(maker.requests.last?.0, .area(rect: chosen, displayID: 1))
            await session.discard()
        }
        XCTAssertEqual(capturer.calls.count, 0); XCTAssertNil(settings.previousArea, "a recording's area is not a screenshot's")
    }

    // MARK: Menu bar

    func testStatusItemBecomesStopAndStops() async throws {
        let host = FakeStatusItemHost()
        let menu = StatusMenuController(actions: FakeActions(isCloudAvailable: false), settings: settings, recorder: session, host: host,
                                        iconWasHidden: {})
        XCTAssertEqual(host.look, .menu)
        try await record()
        XCTAssertEqual(host.look, .recording(time: nil))
        try film(seconds: 1)
        host.onStop?()
        try await until(.idle)
        XCTAssertEqual(host.look, .menu); XCTAssertEqual(finished.count, 1)

        // Hidden by the user, it is there while there is something to stop.
        settings.showMenuBarIcon = false
        XCTAssertFalse(host.isShown)
        try await record()
        XCTAssertTrue(host.isShown)
        await session.discard()
        XCTAssertFalse(host.isShown)
        withExtendedLifetime(menu) {}
    }

    func testElapsedTimeShowsOnlyWithTheSetting() async throws {
        let host = FakeStatusItemHost()
        let menu = StatusMenuController(actions: FakeActions(isCloudAvailable: false), settings: settings, recorder: session, host: host)
        try await record()
        try film(seconds: 62.5)
        XCTAssertEqual(host.look, .recording(time: nil))
        settings.showRecordingTimeInMenuBar = true
        XCTAssertEqual(host.look, .recording(time: "1:02"))
        try film(seconds: 3)
        XCTAssertEqual(host.look, .recording(time: "1:05"))
        withExtendedLifetime(menu) {}
    }

    func testTheStatusItemsLook() {
        let button = NSButton()
        StatusItemLook.menu.dress(button)
        XCTAssertEqual(button.image?.accessibilityDescription, "Not Boring Screenshot"); XCTAssertEqual(button.title, "")
        XCTAssertNil(button.toolTip)
        StatusItemLook.recording(time: nil).dress(button)
        XCTAssertEqual(button.image?.accessibilityDescription, "Stop Recording"); XCTAssertEqual(button.title, "")
        XCTAssertEqual(button.toolTip, "Stop Recording"); XCTAssertEqual(button.image?.isTemplate, true)
        StatusItemLook.recording(time: "1:02").dress(button)
        XCTAssertEqual(button.title, "1:02"); XCTAssertEqual(button.font, Typography.menuBarDigits); XCTAssertEqual(button.imagePosition, .imageLeading)
        StatusItemLook.menu.dress(button)
        XCTAssertEqual(button.title, ""); XCTAssertEqual(button.imagePosition, .imageOnly)
    }

    func testMenuTitleFollowsTheState() throws {
        let actions = FakeActions(isCloudAvailable: false)
        let menu = StatusMenuLayout.buildMenu(actions: actions)
        let item = try XCTUnwrap(menu.items.first { $0.title == "Record Screen" })
        actions.isRecording = true
        menu.update()
        XCTAssertEqual(item.title, "Stop Recording"); XCTAssertEqual(item.image?.accessibilityDescription, "Stop Recording")
        actions.isRecording = false
        menu.update()
        XCTAssertEqual(item.title, "Record Screen"); XCTAssertEqual(item.image?.accessibilityDescription, "Record Screen")
        menu.performActionForItem(at: menu.index(of: item))
        XCTAssertEqual(actions.recordScreenCount, 1)
    }

    // MARK: The app

    func testRecordScreenWhileRecordingStops() async throws {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"),
                                 captureRoot: tmp.appendingPathComponent("Captures"))
        env.recorder = session
        XCTAssertFalse(env.isRecording)
        await session.start(.display(1), RecordingOptions())
        try film(seconds: 1)
        XCTAssertTrue(env.isRecording)
        env.togglePauseRecording()
        XCTAssertEqual(session.state, .paused)
        env.togglePauseRecording()
        env.restartRecording()
        for _ in 0..<3000 where maker.sources.count < 2 { try await Task.sleep(for: .milliseconds(1)) }
        try await until(.recording)
        try film(seconds: 1)
        env.recordScreen()
        try await until(.idle)
        XCTAssertFalse(env.isRecording)
        XCTAssertEqual(maker.requests.count, 2, "no new recording")
        XCTAssertEqual(env.history.entries.count, 1)
        XCTAssertEqual(env.quickAccess.panels.count, 1, "its thumbnail")
        let names = env.otherShortcutActions().map(\.0)
        for name in [KeyboardShortcuts.Name.recordScreen, .pauseResumeRecording, .restartRecording, .toggleCameraFullscreen] {
            XCTAssertTrue(names.contains(name), name.rawValue); XCTAssertNil(name.initialShortcut)
        }
        env.quickAccess.closeAll()
    }

    func testShortcutsForRecordingKeepToThemselves() {
        XCTAssertEqual(shortcuts.shortcut(for: .selectWindow)?.displayString, "Space")
        XCTAssertEqual(shortcuts.shortcut(for: .startVideo)?.displayString, "↩")
        XCTAssertEqual(shortcuts.shortcut(for: .startGIF)?.displayString, "⌥↩")
        let editor = LocalShortcutStore(defaults: settings.userDefaults, isCloudAvailable: false)
        shortcuts.set(LocalShortcut(key: "k"), for: .startVideo)
        XCTAssertEqual(editor.shortcut(for: .toolCrop), LocalShortcut(key: "k"), "the editor's Crop keeps its key")
        XCTAssertEqual(RecordingShortcutStore(defaults: settings.userDefaults, isCloudAvailable: false).shortcut(for: .startVideo), LocalShortcut(key: "k"))
        // Here Space and Return are keys like any other.
        for (key, code) in [(" ", UInt16(49)), ("\r", 36)] {
            XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent(key, keyCode: code), takesSpaceAndReturn: true), .set(LocalShortcut(key: key)))
            XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent(key, keyCode: code)), .refused)
        }
    }
}
