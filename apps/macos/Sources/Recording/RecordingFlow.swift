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
    private let overlay: SelectionOverlayController
    private let settings: AppSettings
    private let notices: NoticePresenting
    private let openMicrophoneSettings: () -> Void
    private let selections: LastSelectionStore
    private let countdown: CountingDown
    /// The display a window is on, and where a window is now.
    private let windowDisplay: (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)?
    private let windowFrame: (CGWindowID) -> CGRect?
    private var isCountingDown = false
    /// What is being recorded, or about to be.
    private var area: ChosenArea = (.zero, 0, .zero)
    private var sessionObserver: AnyCancellable?
    private var screenObserver: NSObjectProtocol?

    init(session: RecordingSession, overlay: SelectionOverlayController, settings: AppSettings, shortcuts: RecordingShortcutStore,
         microphones: MicrophoneProviding, notices: NoticePresenting,
         openMicrophoneSettings: @escaping () -> Void = { SystemSettingsLinks.open(SystemSettingsLinks.microphone, fallback: SystemSettingsLinks.privacy) },
         countdown: CountingDown? = nil, displays: DisplayIdentifying = SystemDisplays(), stage: RecordingStage? = nil,
         windowDisplay: @escaping (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? = CaptureCoordinator.displayContaining,
         windowFrame: @escaping (CGWindowID) -> CGRect? = RecordingWatch.frame(of:)) {
        self.session = session
        self.overlay = overlay
        self.settings = settings
        self.notices = notices
        self.openMicrophoneSettings = openMicrophoneSettings
        self.countdown = countdown ?? SelfTimerController(name: "Recording")
        self.stage = stage ?? RecordingStage()
        self.windowDisplay = windowDisplay
        self.windowFrame = windowFrame
        chooser = RecordChooser(overlay: overlay, settings: settings, shortcuts: shortcuts, microphones: microphones, windowDisplay: windowDisplay)
        selections = LastSelectionStore(settings: settings, displays: displays, slot: \.lastRecordingSelections)
        self.stage.onControl = { [weak self] in self?.perform($0) }
        chooser.onMicrophoneRefused = { [weak self] in self?.tellMicrophoneIsRefused() }
        // `@Published` sends each value before the session has it.
        sessionObserver = session.$state.combineLatest(session.$elapsed).dropFirst().sink { [weak self] state, elapsed in
            MainActor.assumeIsolated { self?.follow(state, elapsed: elapsed) }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stage.screensChanged() }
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
        overlay.dismiss()
        guard await countDownIfWanted() else { return stage.clear() }
        var target = choice.target
        if case .area(_, let id) = target { target = .area(rect: self.area.rect, displayID: id) }
        if case .window = target {} else {
            selections.remember(self.area.rect, display: self.area.displayID, screenFrame: self.area.screenFrame)
        }
        await session.start(target, options)
    }

    private var options: RecordingOptions {
        RecordingOptions(recordsComputerAudio: settings.recordComputerAudio, recordsMicrophone: settings.recordMicrophone,
                         microphoneID: settings.microphoneDeviceID, isMono: settings.recordAudioInMono)
    }

    private func tellMicrophoneIsRefused() {
        let open = Notice.Action(title: "Open Settings", name: "Open the Microphone Settings") { [weak self] in
            // The overlay would cover them.
            self?.overlay.cancel()
            self?.openMicrophoneSettings()
        }
        // This app is not listed there before it has asked.
        notices.show(Notice(title: "Microphone Off", detail: "macOS does not allow this app to use the microphone, so it is not recorded.",
                            role: .microphoneOff, action: chooser.canAskForMicrophone ? nil : open, seconds: 8))
    }

    /// Stops what is being recorded, or ends the countdown to it; false when
    /// there is neither.
    func stopIfRunning() -> Bool {
        if isCountingDown {
            countdown.cancel()
            return true
        }
        guard session.state.isRunning else { return false }
        Task { await session.stop() }
        return true
    }

    /// False when the countdown was cancelled.
    private func countDownIfWanted() async -> Bool {
        guard settings.showRecordingCountdown else { return true }
        isCountingDown = true
        defer { isCountingDown = false }
        guard let (rect, screenFrame) = await countdown.countDown(Self.countdownSeconds, area: area.rect, displayID: area.displayID,
                                                                  screenFrame: area.screenFrame) else { return false }
        area = (rect, area.displayID, screenFrame)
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
        case .idle, .finishing: stage.clear()
        case .recording:
            if settings.showRecordingControls && stage.controls == nil { stage.showControls(beside: area) }
            followWindow()
        case .paused: followWindow()
        case .starting: break
        }
        stage.show(state, elapsed: elapsed)
    }

    /// The dimming and the controls go where the recorded window goes. While
    /// it is not on the screen they stay where it was.
    private func followWindow() {
        guard case .window(let window) = session.target, let frame = windowFrame(window.id), frame != stage.area.rect else { return }
        let display = windowDisplay(frame) ?? (area.displayID, area.screenFrame)
        area = (frame, display.id, display.frame)
        stage.move(to: area)
    }
}
