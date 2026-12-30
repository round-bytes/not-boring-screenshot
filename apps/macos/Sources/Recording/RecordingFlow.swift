import AppKit
import Combine

/// Chooses what to record and starts.
@MainActor
protocol RecordingFlowing: AnyObject {
    /// Asks what to record, on `display`, starting from `area` when there is
    /// one; then counts down if that is on, and starts. Returns when the
    /// recording has begun, or when the user left.
    func open(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect)) async
}

/// A recording as the user sees it: choosing the area, the countdown, the
/// controls and the dimming while it goes on.
@MainActor
final class RecordingFlow: RecordingFlowing {
    static let countdownSeconds = 3
    let session: RecordingSession
    let chooser: RecordChooser
    let stage: RecordingStage
    let inPicture: InPicture
    private let overlay: SelectionOverlayController
    private let settings: AppSettings
    private let notices: NoticePresenting
    private let openSettings: (RecordingPermission) -> Void
    private let selections: LastSelectionStore
    private let countdown: CountingDown
    /// The display a window is on, and where a window is now.
    private let windowDisplay: (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)?
    private let windowFrame: (CGWindowID) -> CGRect?
    /// Hears clicks for the video editor; nil hears none.
    private let tracker: ClickListening?
    private let focus: FocusControlling?
    /// Where the pointer is now, in global coordinates; nil follows none.
    private let pointer: (() -> CGPoint)?
    private let shapes: PointerShapes?
    private var following: Task<Void, Never>?
    /// Set from the moment a recording asks for Do Not Disturb until it ends;
    /// true when it was turned on.
    private var quieting: Task<Bool, Never>?
    private var isCountingDown = false
    /// While a recording that was chosen waits for the camera; false again
    /// when it is called off.
    private var isPreparing = false
    /// What is being recorded, or about to be.
    private var area: ChosenArea = (.zero, 0, .zero)
    private var sessionObserver: AnyCancellable?
    private var screenObserver: NSObjectProtocol?

    init(session: RecordingSession, overlay: SelectionOverlayController, settings: AppSettings, shortcuts: RecordingShortcutStore,
         inputs: RecordingInputs, access: RecordingAccess? = nil, notices: NoticePresenting,
         openSettings: @escaping (RecordingPermission) -> Void = { $0.openSettings() },
         countdown: CountingDown? = nil, displays: DisplayIdentifying = SystemDisplays(), stage: RecordingStage? = nil,
         windowDisplay: @escaping (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? = CaptureCoordinator.displayContaining,
         windowFrame: @escaping (CGWindowID) -> CGRect? = RecordingWatch.frame(of:), tracker: ClickListening? = nil, focus: FocusControlling? = nil, pointer: (() -> CGPoint)? = nil,
         shapes: PointerShapes? = nil) {
        self.shapes = shapes
        self.pointer = pointer
        self.tracker = tracker
        self.focus = focus
        self.session = session
        self.overlay = overlay
        self.settings = settings
        self.notices = notices
        self.openSettings = openSettings
        inPicture = InPicture(inputs: inputs, settings: settings, notices: notices)
        self.countdown = countdown ?? SelfTimerController(name: String(localized: .cardRecording))
        self.stage = stage ?? RecordingStage()
        self.windowDisplay = windowDisplay
        self.windowFrame = windowFrame
        chooser = RecordChooser(overlay: overlay, settings: settings, shortcuts: shortcuts, inputs: inputs, access: access,
                                windowDisplay: windowDisplay)
        selections = LastSelectionStore(settings: settings, displays: displays, slot: \.lastRecordingSelections)
        self.stage.onControl = { [weak self] in self?.perform($0) }
        chooser.onRefused = { [weak self] in self?.tell($0, $1) }
        session.onPresenterOverlay = { [weak self] in self?.inPicture.presenterOverlay($0) }
        session.onMicrophoneLevel = { [weak self] in self?.stage.controls?.showMicrophone(level: $0) }
        // `@Published` sends each value before the session has it.
        sessionObserver = session.$state.combineLatest(session.$elapsed).dropFirst().sink { [weak self] state, elapsed in
            MainActor.assumeIsolated { self?.follow(state, elapsed: elapsed) }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    deinit {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    func open(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect)) async {
        // One at a time: asking for another stops the one going on. One that
        // is only being completed is waited for.
        if session.state != .idle {
            let wasRunning = session.state.isRunning
            await session.stop()
            if wasRunning { return }
        }
        let remembered = settings.rememberRecordingSelection ? selections.rect(for: display.id, screenFrame: display.frame) : nil
        let start = area ?? (remembered ?? SelectionModel.defaultRect(in: display.frame), display.id, display.frame)
        guard let choice = await chooser.choose(from: start) else { return overlay.dismiss() }
        self.area = choice.area
        let isWholeDisplay = choice.target == .display(choice.area.displayID)
        // Up before the overlay goes, so the screen does not flash.
        if settings.dimScreenWhileRecording && !isWholeDisplay { stage.dim(around: choice.area) }
        inPicture.show(in: choice.area.rect)
        overlay.dismiss()
        guard await countDownIfWanted(), await prepare() else {
            inPicture.clear()
            return stage.clear()
        }
        var target = choice.target
        if case .area(_, let id) = target { target = .area(rect: self.area.rect, displayID: id) }
        if case .window = target {} else {
            selections.remember(self.area.rect, display: self.area.displayID, screenFrame: self.area.screenFrame)
        }
        var options = options(for: choice.media)
        options.includesOverlays = !inPicture.panels.isEmpty
        options.hidesNotifications = settings.hideNotificationsInRecordings
        await session.start(target, options, as: choice.media)
    }

    /// What goes into the picture is there before the first one is taken.
    /// False when the recording was called off meanwhile.
    private func prepare() async -> Bool {
        isPreparing = true
        defer { isPreparing = false }
        await inPicture.ready()
        return isPreparing
    }

    private func options(for media: MediaType) -> RecordingOptions {
        // Without sound, which a GIF does not have.
        guard media != .gif else { return RecordingOptions(fps: settings.gifFPS, showsCursor: settings.showCursorInRecordings) }
        let later = settings.editPointerLater && settings.showCursorInRecordings && pointer != nil
        return RecordingOptions(fps: settings.videoFPS.framesPerSecond, maxHeight: settings.maxVideoResolution.maxHeight,
                                scaleTo1x: settings.scaleRetinaVideosTo1x, showsCursor: settings.showCursorInRecordings && !later,
                                recordsComputerAudio: settings.recordComputerAudio, recordsMicrophone: settings.recordMicrophone,
                                microphoneID: settings.microphoneDeviceID, isMono: settings.recordAudioInMono,
                                mergesSound: settings.recordAudioOnOneTrack,
                                addsPointerAfter: later)
    }

    /// A part of the recording stays off.
    private func tell(_ permission: RecordingPermission, _ refusal: PermissionRefusal) {
        let open = Notice.Action(title: String(localized: .settingsRecordingOpenSystemSettings), name: String(localized: .settingsRecordingOpenNamedSettings(name: permission.settingsName))) { [weak self] in
            // The overlay would cover them.
            self?.overlay.cancel()
            self?.openSettings(permission)
        }
        // The system's question has a button of its own, and this app is not
        // listed in the settings before it has asked.
        notices.show(Notice(title: String(localized: .recordingPartOff(part: permission.toggle)), detail: permission.explanation(refusal), role: permission.role,
                            action: refusal == .refused ? open : nil, seconds: Notice.long))
    }

    /// Stops what is being recorded, or ends the countdown to it; false when
    /// there is neither.
    func stopIfRunning() -> Bool {
        if isCountingDown {
            countdown.cancel()
            return true
        }
        if isPreparing {
            isPreparing = false
            return true
        }
        guard session.state.isRunning else { return false }
        Task { await session.stop() }
        return true
    }

    /// Over all of what is recorded, and back.
    func toggleCameraFullscreen() { inPicture.camera?.toggleFullscreen() }

    /// False when the countdown was cancelled.
    private func countDownIfWanted() async -> Bool {
        guard settings.showRecordingCountdown else { return true }
        isCountingDown = true
        defer { isCountingDown = false }
        guard let (rect, screenFrame) = await countdown.countDown(Self.countdownSeconds, area: area.rect, displayID: area.displayID,
                                                                  screenFrame: area.screenFrame) else { return false }
        area = (rect, area.displayID, screenFrame)
        inPicture.move(to: rect)
        return true
    }

    private func perform(_ control: RecordingControl) {
        switch control {
        case .stop: Task { await session.stop() }
        case .pause: session.togglePause()
        case .restart: Task { await session.restart() }
        case .discard: Task { await session.discard() }
        }
    }

    /// The session went on: what is on screen follows.
    private func follow(_ state: RecordingState, elapsed: TimeInterval) {
        switch state {
        case .idle, .finishing:
            stage.clear()
            inPicture.clear()
            tracker?.stop()
            endQuiet()
            following?.cancel()
            following = nil
        case .recording:
            tracker?.start { [weak self] in self?.note(click: $0) }
            beginQuiet()
            followPointer()
            if settings.showRecordingControls && stage.controls == nil { stage.showControls(beside: area) }
            followWindow()
        case .paused: followWindow()
        case .starting: break
        }
        stage.show(state, elapsed: elapsed)
    }

    private func beginQuiet() {
        guard quieting == nil, settings.hideNotificationsInRecordings, let focus else { return }
        quieting = Task { [weak self] in
            let done = await focus.setDoNotDisturb(true)
            if !done { self?.tellNotQuiet() }
            return done
        }
    }

    /// Off again, but only what was turned on here.
    private func endQuiet() {
        guard let quieting, let focus else { return }
        self.quieting = nil
        Task { if await quieting.value { _ = await focus.setDoNotDisturb(false) } }
    }

    private func tellNotQuiet() {
        let open = Notice.Action(title: String(localized: .recordingOpenShortcuts), name: String(localized: .recordingOpenShortcuts)) {
            ShortcutsFocus.openShortcuts()
        }
        notices.show(Notice(title: String(localized: .recordingFocusFailed),
                            detail: String(localized: .recordingFocusSetUp(on: ShortcutsFocus.onName, off: ShortcutsFocus.offName)),
                            role: .failure, action: open, seconds: 10))
    }

    /// Where in the picture a click at `point` (global) was.
    private func note(click point: CGPoint) {
        guard let (at, _) = inPicture(point) else { return }
        session.noteClick(at: at)
    }

    /// `point` as a share of the recorded picture, and how many points wide
    /// that picture is.
    private func inPicture(_ point: CGPoint) -> (CGPoint, CGFloat)? {
        let shown: CGRect
        if case .display = session.target { shown = area.screenFrame } else { shown = area.rect }
        guard shown.width > 0, shown.height > 0 else { return nil }
        return (CGPoint(x: (point.x - shown.minX) / shown.width, y: (point.y - shown.minY) / shown.height), shown.width)
    }

    /// Thirty times a second, for as long as it records.
    private func followPointer() {
        guard following == nil, let pointer else { return }
        following = Task { [weak self] in
            var round = 0
            while !Task.isCancelled {
                if let self, let (at, wide) = self.inPicture(pointer()) {
                    self.session.notePointer(at: at, pointsWide: wide)
                    // Its look changes less often than its place.
                    if round.isMultiple(of: 2), let shape = self.shapes?.now() { self.session.notePointer(shape: shape) }
                }
                round += 1
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    /// The displays were rearranged.
    private func screensChanged() {
        stage.screensChanged()
        guard let moved = stage.rearranged(area) else { return }
        area = moved
        inPicture.move(to: moved.rect)
    }

    /// The dimming and the controls go where the recorded window goes. While
    /// it is not on the screen they stay where it was.
    private func followWindow() {
        guard case .window(let window) = session.target, let frame = windowFrame(window.id), frame != stage.area.rect else { return }
        let display = windowDisplay(frame) ?? (area.displayID, area.screenFrame)
        area = (frame, display.id, display.frame)
        stage.move(to: area)
        inPicture.move(to: frame)
    }
}
