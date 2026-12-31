import AppKit
import Combine
import KeyboardShortcuts
import os

/// Constructs and holds the app's shared services. The one place where the
/// concrete types are chosen; everything else receives what it needs.
@MainActor
final class AppEnvironment: AppActions, PermissionPresenting, CaptureHooks, CaptureDestinations {
    static let repositoryURL = URL(string: "https://github.com/round-bytes/not-boring-screenshot")!
    static let issuesURL = repositoryURL.appendingPathComponent("issues")

    let settings: AppSettings
    let permission: ScreenCapturePermission
    /// Whether uploads work. Every upload control (thumbnail button, ⌘U and
    /// menu item; editor button and menu item; the after-capture rows) reads
    /// this one value and is absent while it is false, so the app shows no
    /// dead controls. The Cloud tab in Settings is always there. The app's
    /// entry point turns it on.
    let isCloudAvailable: Bool
    /// Where uploads go; none in tests that do not hand one in. Making it
    /// reads nothing from the Keychain and calls nothing in the core.
    let uploadDestination: UploadDestination?
    /// Settings › Cloud, over the same service as `uploadDestination`; none
    /// in tests that do not hand one in.
    let cloudSettings: CloudSettingsModel?
    /// Runs the uploads: nil without a destination.
    private(set) lazy var uploads: UploadCoordinator? = uploadDestination.map { destination in
        let uploads = UploadCoordinator(
            destination: destination,
            settings: settings, pasteboard: pasteboard,
            setStatus: { [weak self] status, id in self?.showUploadStatus(status, for: id) },
            showCloudSettings: { [weak self] in self?.showCloudSettings() },
            actions: actions, store: store,
            isBeingMade: { [weak self] id in self?.quickAccess.isMaking(id) ?? false })
        uploads.onEarlyLink = { [weak self] in
            self?.notices.show(Notice(title: String(localized: .noticeLinkCopied), detail: String(localized: .noticeLinkEarly), role: .upload))
        }
        return uploads
    }
    let store: CaptureStore
    /// Past captures, for the Capture History window.
    let history: HistoryStore
    private var historyRetention: AnyCancellable?
    private var historyTimer: Timer?
    /// The editor's shortcuts (Settings → Shortcuts), beside the settings.
    let editorShortcuts: LocalShortcutStore
    /// Those that work while choosing what to record.
    let recordingShortcuts: RecordingShortcutStore
    /// The one that starts and ends a scrolling capture.
    let scrollingShortcuts: ScrollingShortcutStore
    /// The beep for an action with nothing to act on; tests count it.
    var beep: () -> Void = { NSSound.beep() }
    /// The pasteboard captures are copied to, and Open From Clipboard reads.
    /// Replaceable before the first copy, for tests.
    var pasteboard: NSPasteboard = .general
    /// This session's screenshots, oldest first, for Pin and Annotate Last
    /// Screenshot.
    private(set) var recentCaptures: [Capture] = []
    /// Readably named copies for dragging, and the converted file on the
    /// clipboard when the export format is not PNG.
    private(set) lazy var dragCopies = DragCopyJanitor(store: store)
    /// Another one in tests, set before anything is saved.
    lazy var savePanel: SavePanelPresenting = SystemSavePanel(settings: settings)
    private(set) lazy var actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: savePanel,
                                                   exportCopies: dragCopies, names: names)
    /// What each capture is called.
    private let names: CaptureNames
    private(set) lazy var namePrompt: NamePromptController = {
        let prompt = NamePromptController { [weak self] in self?.namePromptFrame(for: $0, size: $1) ?? CGRect(origin: .zero, size: $1) }
        prompt.onEnd = { [weak self] in self?.quickAccess.nameWasSettled($0) }
        names.prompt = prompt
        return prompt
    }()
    private lazy var selection: SelectionOverlayController = {
        let controller = SelectionOverlayController(settings: settings)
        controller.onChoosing = { [weak self] in self?.quickAccess.standAside($0) }
        return controller
    }()
    /// Replaceable before the first capture, for tests.
    lazy var errors: ErrorPresenting = AlertErrorPresenter()
    /// The Control copy-only variants. Replaceable before the shortcuts are
    /// registered, for tests.
    lazy var controlCopy = ControlCopyShortcuts()
    private var controlVariantPauses: Set<ControlVariantPause> = []
    private(set) lazy var quickAccess: QuickAccessController = {
        let controller = QuickAccessController(settings: settings, actions: actions, hooks: self)
        controller.errors = errors
        controller.tips = AppDelegate.isRunningTests ? nil : QuickTips(defaults: settings.userDefaults)
        controller.dragCopies = dragCopies
        controller.onForgotten = { [weak self] id in self?.discardSessionIfUnused(id) }
        controller.onDeleted = { [weak self] id in
            // Its session file goes with it.
            self?.cancelUpload(id)
            self?.history.remove(id)
            self?.openingTrims.remove(id)
            self?.openTrim(for: id)?.discard()
        }
        controller.onCancelled = { [weak self] id in self?.gifs.cancel(id) }
        controller.onCancelUpload = { [weak self] id in self?.cancelUpload(id) }
        controller.isUploading = { [weak self] id in self?.uploads?.isUploading(id) ?? false }
        controller.isTrimBeingSaved = { [weak self] id in self?.openTrim(for: id)?.isExporting ?? false }
        return controller
    }()
    private(set) lazy var pins: PinController = {
        let controller = PinController(actions: actions, hooks: self, settings: settings)
        controller.errors = errors
        controller.notices = notices
        controller.dragCopies = dragCopies
        controller.extractText = { [weak self] in self?.extractText(from: $0) }
        controller.onUnpinned = { [weak self] id in self?.discardSessionIfUnused(id) }
        return controller
    }()
    /// The shutter sound and the Shutter sound popup's preview.
    let sound: SoundPlaying
    private lazy var desktopIcons = DesktopIconsController(settings: settings)
    private(set) lazy var notices = NoticeController()
    /// The preset Settings › Screenshots chose, with the picture its image
    /// fill needs; the desktop picture is the captured display's.
    private func screenshotBackdrop(on displayID: CGDirectDisplayID) -> PresetBackdrop? {
        guard let id = settings.screenshotBackgroundPreset,
              let preset = backgrounds.presets.first(where: { $0.id == id }) else { return nil }
        var backdrop = PresetBackdrop(background: preset.background)
        if case .image(let image) = preset.background.fill {
            backdrop.imageFile = image == EditorWindowController.desktopImageID
                ? SystemWallpaper().desktopImageURL(for: NSScreen.screens.first { $0.displayID == displayID })
                : backgrounds.url(forImage: image)
        }
        return backdrop
    }

    private lazy var textCapture = TextCapture(settings: settings, pasteboard: pasteboard, notice: notices)
    private(set) lazy var coordinator: CaptureCoordinator = {
        let coordinator = CaptureCoordinator(
            capturer: SCKScreenCapturer(hidesDesktopIcons: { [settings] in settings.hideDesktopIconsWhileCapturing }), permission: permission, permissionUI: self,
            selection: selection, presenter: self, errors: errors,
            store: store, settings: settings, actions: actions,
            currentDisplay: { AppEnvironment.displayUnderPointer() }, sound: sound, wallpaper: SystemWallpaper(),
            allInOne: AllInOneController(overlay: selection), selfTimer: SelfTimerController(), recording: recordingFlow, scrolling: scrollingFlow,
            backgroundPreset: { [weak self] in self?.screenshotBackdrop(on: $0) },
            recognizeText: { [weak self] in self?.textCapture.begin($0, lineBreaks: $1) },
            namePrompt: namePrompt)
        coordinator.onCaptured = { [weak self] in self?.recordCapture($0, disposition: $1) }
        coordinator.onSaved = { [weak self] in self?.captureDidSave($0) }
        coordinator.onUnseen = { [weak self] in Notice.went(savedTo: $0, copied: $1).map { self?.notices.show($0) } }
        coordinator.frontWindow = CaptureSource.front
        return coordinator
    }()

    private let log = Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "app")
    private(set) lazy var settingsWindow = SettingsWindowController(environment: self)
    /// The welcome guide. Created at launch (in `start`), so it knows whether
    /// the permission was granted before this process began.
    private(set) lazy var onboarding: OnboardingModel = {
        let model = OnboardingModel(permission: permission, settings: settings, offersCloud: isCloudAvailable)
        model.onKeysTaken = { [weak self, weak model] keys in
            // The guide shows it itself.
            guard model?.isActive == false else { return }
            self?.notices.show(Self.notice(forTaken: keys))
        }
        return model
    }()
    private lazy var onboardingWindow = OnboardingWindowController(
        model: onboarding,
        onOpen: { [weak self] in self?.regularWindowDidOpen() },
        onClose: { [weak self] in self?.regularWindowDidClose() },
        setUpCloud: { [weak self] in self?.showCloudSettings() }
    )
    private lazy var historyWindow = HistoryWindowController(
        history: history, retention: { [settings] in settings.historyRetention },
        setRetention: { [settings] in settings.historyRetention = $0 },
        perform: { [weak self] in self?.perform($0, on: $1) },
        openSettings: { [weak self] in self?.settingsWindow.show(tab: .advanced) })
    /// The app in front, when it is not this one; tests answer.
    var frontmostApp: () -> String? = {
        let app = NSWorkspace.shared.frontmostApplication
        return app?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : app?.bundleIdentifier
    }
    let inputs: RecordingInputs
    /// What macOS lets a recording use, for the record bar and Settings.
    let recordingAccess: RecordingAccess
    private var madeRecorder: RecordingSession?
    /// Chooses what to record and shows the recording going on.
    private(set) lazy var recordingFlow: RecordingFlow = {
        let flow = RecordingFlow(session: recorder, overlay: selection, settings: settings, shortcuts: recordingShortcuts,
                                 inputs: inputs, access: recordingAccess, notices: notices,
                                 tracker: AppDelegate.isRunningTests ? nil : SystemClicks(),
                                 focus: AppDelegate.isRunningTests ? nil : ShortcutsFocus(),
                                 pointer: AppDelegate.isRunningTests ? nil : { NSEvent.mouseLocation },
                                 shapes: AppDelegate.isRunningTests ? nil : PointerShapes())
        flow.chooser.onOpenSettings = { [weak self] in self?.settingsWindow.show(tab: .recording) }
        return flow
    }()
    /// Stitches a scrolling capture. Replaceable before the first one, for
    /// tests, and so are the keys it holds in every app meanwhile.
    lazy var scrollingSession = ScrollingSession(
        sources: ScreenSources(hidesDesktopIcons: { [settings] in settings.hideDesktopIconsWhileCapturing }), watch: RecordingWatch())
    lazy var scrollingKeys = SessionKeys()
    /// What scrolls the page for the user. Replaceable like them.
    lazy var scrolls: ScrollSending = SystemScrolls()
    private(set) lazy var scrollingGuide: ScrollingGuide = {
        let guide = ScrollingGuide(defaults: settings.userDefaults)
        guide.onStart = { [weak self] in self?.scrollingCapture() }
        return guide
    }()
    private(set) lazy var scrollingFlow: ScrollingFlow = {
        scrollingSession.onNotice = { [weak self] in
            self?.notices.show(Notice(title: String(localized: .noticeScrollingCapture), detail: $0, role: .captureScrolling, seconds: Notice.long, lines: 4))
        }
        return ScrollingFlow(session: scrollingSession, overlay: selection, shortcuts: scrollingShortcuts,
                             autoScroll: AutoScrollSwitch(settings, permission: scrolls, notices: notices), scrolls: scrolls, keys: scrollingKeys, guide: AppDelegate.isRunningTests ? nil : scrollingGuide, mayStart: { [weak self] in
            // One or the other: both follow the screen and hold keys.
            guard let self, recorder.state != .idle else { return true }
            refuse(String(localized: .noticeStopRecordingFirst))
            return false
        })
    }()
    /// Makes the GIFs, once their movies are recorded.
    private(set) lazy var gifs: GIFMaker = {
        let maker = GIFMaker(store: store)
        maker.onProgress = { [weak self] in self?.quickAccess.setStatus(.making($1), for: $0) }
        maker.onEnded = { [weak self] in self?.gifEnded($0, $1) }
        return maker
    }()
    private var isQuitting = false
    /// How long quitting waits for a movie or a GIF to be completed.
    var quitLimit = Duration.seconds(20)
    private var openRegularWindows = 0
    /// Editor sessions, kept after their window closes so a capture can be
    /// re-edited.
    private let editorSessions = EditorRegistry()
    /// The Background panel's presets, added images and last used, for
    /// every editor.
    private lazy var backgrounds = BackgroundStore(directory: BackgroundStore.defaultDirectory, settings: settings)
    private var editors: [UUID: EditorWindowController] = [:]
    /// The open editors' captures, oldest first, so a new editor opens
    /// offset from the newest.
    private var editorOrder: [UUID] = []
    /// The open Trim windows, oldest first, and the recordings whose window
    /// is about to open.
    private(set) var trims: [TrimWindowController] = []
    private var openingTrims: Set<UUID> = []

    init(settings: AppSettings = AppSettings(), permission: ScreenCapturePermission = SystemScreenCapturePermission(),
         isCloudAvailable: Bool = false, uploadDestination: UploadDestination? = nil,
         cloudSettings: CloudSettingsModel? = nil, sound: SoundPlaying? = nil,
         inputs: RecordingInputs = .system, historyRoot: URL? = nil, captureRoot: URL = CaptureStore.defaultRoot) {
        self.inputs = inputs
        recordingAccess = RecordingAccess(inputs)
        self.settings = settings
        self.permission = permission
        self.isCloudAvailable = isCloudAvailable
        self.uploadDestination = uploadDestination
        self.cloudSettings = cloudSettings
        self.sound = sound ?? SoundPlayer()
        editorShortcuts = LocalShortcutStore(defaults: settings.userDefaults, isCloudAvailable: isCloudAvailable)
        recordingShortcuts = RecordingShortcutStore(defaults: settings.userDefaults, isCloudAvailable: isCloudAvailable)
        scrollingShortcuts = ScrollingShortcutStore(defaults: settings.userDefaults, isCloudAvailable: isCloudAvailable)
        store = CaptureStore(root: captureRoot)
        history = HistoryStore(root: historyRoot ?? Self.historyRoot, retention: { [settings] in settings.historyRetention })
        names = CaptureNames(settings: settings)
        // The new value arrives before the setting has it.
        historyRetention = settings.$historyRetention.dropFirst().removeDuplicates().sink { [weak self] retention in
            MainActor.assumeIsolated { self?.history.purge(keeping: retention) }
        }
        names.onRename = { [weak self] id, name in MainActor.assumeIsolated { self?.history.rename(id, to: name) } }
    }

    /// The user's history, never under tests.
    private static var historyRoot: URL {
        guard AppDelegate.isRunningTests else { return HistoryStore.defaultRoot }
        return FileManager.default.temporaryDirectory.appendingPathComponent("nbs-tests-history-\(UUID().uuidString)", isDirectory: true)
    }

    /// The app was opened again (Finder, Spotlight, the Dock) while running.
    /// With the menu bar icon hidden this is the way back in: Settings opens.
    func handleReopen() {
        guard !settings.showMenuBarIcon else { return }
        showSettings()
    }

    /// First-run work that needs the UI. Never prompts for anything by itself.
    func start() {
        purgeOldCaptures()
        history.purge()
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.history.purge() } }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        historyTimer = timer
        // Build the selection panels now, so the first capture shows them instantly.
        _ = selection
        AllInOneShortcut.moveFromWindow(in: KeyboardShortcutsStore(), settings: settings)
        registerShortcuts()
        onboarding.resumeWaitingForSystemKeys()
        if OnboardingModel.shouldShowAtLaunch(settings: settings) {
            onboarding.start(at: nil)
            onboardingWindow.show()
        }
    }

    /// Registers the global shortcuts. Called once at launch.
    func registerShortcuts() {
        var captures: [(KeyboardShortcuts.Name, String, (CaptureTrigger) -> Void)] = [
            (.allInOne, "all-in-one", { [weak self] in self?.startAllInOne(trigger: $0) }),
            (.captureArea, "area", { [weak self] in self?.startCapture(.area, trigger: $0) }),
            (.capturePreviousArea, "previous area", { [weak self] trigger in
                guard let self else { return }
                Task { await self.coordinator.startPreviousArea(trigger: trigger) }
            }),
            (.captureWindow, "window", { [weak self] in self?.startCapture(.window, trigger: $0) }),
            (.captureFullscreen, "fullscreen", { [weak self] in self?.startCapture(.fullscreen, trigger: $0) }),
            (.selfTimer, "self-timer", { [weak self] in self?.startSelfTimer(trigger: $0) }),
        ]
        for name in KeyboardShortcuts.Name.captureNames {
            guard let after = name.areaAction else { continue }
            // Capture Area & Upload to Cloud exists only while uploads work.
            if name == .captureAreaUpload && !isCloudAvailable { continue }
            captures.append((name, name.rawValue, { [weak self] trigger in
                guard let self else { return }
                self.startCapture(.area, trigger: trigger, disposition: .shortcut(after, settings: self.settings))
            }))
        }
        for (name, label, action) in captures {
            KeyboardShortcuts.onKeyDown(for: name) { [log] in
                log.notice("capture shortcut fired: \(label, privacy: .public)")
                // Control in the user's own shortcut does not mean copy-only.
                let includesControl = KeyboardShortcuts.getShortcut(for: name)?.modifiers.contains(.control) ?? false
                action(.shortcut(includesControl: includesControl))
            }
        }
        // The same keys with Control added copy to the clipboard only.
        controlCopy.start(Dictionary(uniqueKeysWithValues: captures.map { name, label, action in
            (name, { [log] in
                log.notice("copy shortcut fired: \(label, privacy: .public)")
                action(.copyShortcut)
            })
        }))
        for (name, action) in otherShortcutActions() {
            KeyboardShortcuts.onKeyDown(for: name) { [weak self] in
                guard let self else { return }
                action(self)
            }
        }
    }

    /// What each global shortcut that is not a capture does.
    func otherShortcutActions() -> [(KeyboardShortcuts.Name, (AppEnvironment) -> Void)] {
        [
            (.toggleDesktopIcons, { $0.toggleDesktopIcons() }),
            (.openCaptureHistory, { $0.showCaptureHistory() }),
            (.restoreLastCapture, { $0.restoreRecentlyClosed() }),
            (.scrollingCapture, { $0.scrollingCapture() }),
            (.captureText, { $0.captureText(lineBreaks: nil) }),
            (.captureTextWithLineBreaks, { $0.captureText(lineBreaks: true) }),
            (.captureTextWithoutLineBreaks, { $0.captureText(lineBreaks: false) }),
            (.recordScreen, { $0.recordScreen() }),
            (.pauseResumeRecording, { $0.togglePauseRecording() }),
            (.restartRecording, { $0.restartRecording() }),
            (.toggleCameraFullscreen, { $0.recordingFlow.toggleCameraFullscreen() }),
            (.toggleOverlays, { $0.toggleOverlays() }),
            (.saveAllOverlays, { $0.saveAllOverlays() }),
            (.closeAllOverlays, { $0.closeAllOverlays() }),
            (.pinImageFromFile, { $0.pinImageFromFile() }),
            (.togglePins, { $0.togglePinnedVisibility() }),
            (.closeAllPins, { $0.closeAllPinned() }),
            (.pinLastScreenshot, { $0.pinLastScreenshot() }),
            (.annotateOpenFile, { $0.openImage() }),
            (.annotateFromClipboard, { $0.annotateFromClipboard() }),
            (.annotateLastScreenshot, { $0.annotateLastScreenshot() }),
        ]
    }

    /// The app is quitting: a name being typed is taken, and the save that
    /// waited for it happens.
    func finishBeforeQuitting() {
        names.prompt?.finish(nil, isSaving: false)
    }

    // MARK: Recording

    /// Made when it is first asked for; making it touches nothing outside
    /// the app. Tests put their own in before anything else asks.
    var recorder: RecordingSession {
        get {
            if let madeRecorder { return madeRecorder }
            let session = RecordingSession(
                store: store, sources: ScreenSources(hidesDesktopIcons: { [settings] in settings.hideDesktopIconsWhileCapturing }),
                microphones: inputs.microphones, watch: RecordingWatch(), ticker: SecondTicker(every: 0.25))
            self.recorder = session
            return session
        }
        set {
            madeRecorder = newValue
            newValue.frontWindow = CaptureSource.front
            newValue.onFinished = { [weak self] in self?.recordingFinished($0, for: $1) }
            newValue.onNotice = { [weak self] in
                self?.notices.show(Notice(title: String(localized: .noticeScreenRecording), detail: $0, role: .record, seconds: Notice.long, lines: 4))
            }
        }
    }

    private func recordingFinished(_ movie: Capture, for media: MediaType) {
        // For a GIF as well: should the app not live to make it, the movie
        // is there.
        recordCapture(movie)
        guard media == .gif else { return afterRecording(movie) }
        quickAccess.setStatus(.making(0), for: movie.id)
        gifs.make(from: movie, settings.gifOptions)
        guard !isQuitting else { return }
        suggestVideo(insteadOf: movie)
        // The rest waits for the GIF.
        if settings.showOverlayAfterRecording { present(movie) }
    }

    /// What Settings › General › After capture says for recordings, in the
    /// order it is done for screenshots. A GIF has had its card since the
    /// recording ended.
    private func afterRecording(_ capture: Capture, isGIF: Bool = false) {
        // There will be no thumbnail to save it from, and no clipboard file.
        guard !isQuitting else { return saveBeforeQuitting(capture) }
        let wanted = AfterCaptureAction.checkedForRecordings(in: settings, isCloudAvailable: isCloudAvailable)
        let capture = wanted.contains(.save) ? coordinator.save(capture) : capture
        let copied = wanted.contains(.copy) ? actions.copy(capture) : nil
        if wanted.contains(.upload) { upload(capture) }
        // It cannot be made again: with nothing else to keep it, it gets its
        // thumbnail all the same. The clipboard keeps nothing for long.
        let isKept = capture.savedURL != nil || history.contains(capture.id) || quickAccess.contains(id: capture.id)
        if !isKept || wanted.contains(.showOverlay) && !isGIF { present(capture) }
        // Not a GIF that was kept as a video: nobody asked for that one.
        let opensEditor = wanted.contains(.openVideoEditor) && !isGIF
        if opensEditor { trim(capture) }
        // An upload tells its own end.
        guard !opensEditor, !wanted.contains(.upload), !quickAccess.showsCard(for: capture.id) else { return }
        Notice.went(savedTo: wanted.contains(.save) ? capture.savedURL : nil, copied: copied).map(notices.show)
    }

    private static let longGIF: TimeInterval = 60

    private func suggestVideo(insteadOf movie: Capture) {
        guard let duration = movie.duration, duration.rounded() > Self.longGIF else { return }
        notices.show(Notice(title: String(localized: .noticeLongGif), detail: String(localized: .noticeLongGifDetail),
                            role: .recordGIF, seconds: Notice.long))
    }

    private func gifEnded(_ movie: Capture, _ result: GIFMaker.Result) {
        let capture: Capture
        var failure: Notice?
        switch result {
        case .cancelled: return                                  // the card went with it
        case .made(let gif):
            capture = gif
            // Unless the movie was deleted there.
            if history.contains(gif.id) { recordCapture(gif) }
        case .failed(let error):
            capture = movie
            failure = .failure(String(localized: .noticeGifNotMade), String(localized: .noticeGifNotMadeDetail(error: error.localizedDescription)))
        }
        quickAccess.update(capture)
        quickAccess.setStatus(.idle, for: capture.id)
        afterRecording(capture, isGIF: true)
        // Last, so that a word about where the video went does not take its place.
        failure.map(notices.show)
    }

    private func saveBeforeQuitting(_ capture: Capture) {
        do {
            captureDidSave(capture.saved(at: try actions.saveToExportLocation(capture)))
        } catch {
            log.error("a recording was not saved at quit: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Asks whether to quit while `count` captures upload: true quits.
    /// Replaceable for tests, which show no alert.
    var confirmQuitWhileUploading: (_ count: Int) -> Bool = { count in
        ScreenPresence.runModal(AppEnvironment.quitWhileUploadingAlert(count: count)) == .alertFirstButtonReturn
    }

    /// The question asked before quitting while `count` captures upload.
    static func quitWhileUploadingAlert(count: Int) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: .alertUploadsRunning(count: count))
        alert.informativeText = String(localized: count == 1 ? .alertUploadsRunningDetailOne : .alertUploadsRunningDetailMany)
        alert.addButton(withTitle: String(localized: .alertQuit)).hasDestructiveAction = true
        alert.addButton(withTitle: String(localized: .commonCancel))
        return alert
    }

    /// Whether the app may quit now. While a capture uploads, the person is
    /// asked first: Cancel keeps the app, Quit stops the uploads. While
    /// something is being recorded, made into a GIF or trimmed, it may not
    /// quit yet: `reply` is called when that is complete, or when it takes
    /// too long to keep a logout waiting.
    func shouldTerminate(reply: @escaping () -> Void) -> NSApplication.TerminateReply {
        if let uploads, uploads.isUploadingAny {
            guard confirmQuitWhileUploading(uploads.uploadCount) else { return .terminateCancel }
            uploads.cancelAll()
        }
        let isRecording = madeRecorder.map { $0.state != .idle } ?? false
        guard isRecording || gifs.isBusy || trims.contains(where: \.isExporting) else { return .terminateNow }
        isQuitting = true
        var reply: (() -> Void)? = reply
        func quit() {
            reply?()
            reply = nil
        }
        Task {
            if isRecording { await madeRecorder?.stop() }
            await gifs.finish()
            for trim in trims { await trim.finish() }
            quit()
        }
        Task {
            try? await Task.sleep(for: quitLimit)
            gifs.giveUp().forEach(saveBeforeQuitting)
            quit()
        }
        return .terminateLater
    }

    // MARK: Capture

    private func startCapture(_ kind: CaptureKind, trigger: CaptureTrigger = .menu, disposition: CaptureDisposition = .settings) {
        Task { await coordinator.start(kind, trigger: trigger, disposition: disposition) }
    }

    private func startAllInOne(trigger: CaptureTrigger = .menu) {
        Task { await coordinator.startAllInOne(trigger: trigger) }
    }

    private func startSelfTimer(trigger: CaptureTrigger = .menu) {
        Task { await coordinator.startSelfTimer(trigger: trigger) }
    }

    func setControlVariantsPaused(_ paused: Bool, for reason: ControlVariantPause) {
        if paused { controlVariantPauses.insert(reason) } else { controlVariantPauses.remove(reason) }
        // The status menu closing while Settings is still key keeps them off.
        controlCopy.isPaused = !controlVariantPauses.isEmpty
    }

    /// Remembers a finished capture in the history, unless it was only
    /// copied, and a screenshot for the "Last Screenshot" actions.
    func recordCapture(_ capture: Capture, disposition: CaptureDisposition = .settings) {
        if disposition != .only(.copy) { history.record(capture, name: names.name(for: capture), sourceApp: frontmostApp()) }
        guard !capture.media.isRecording else { return }
        recentCaptures.removeAll { $0.id == capture.id }
        recentCaptures.append(capture)
        if recentCaptures.count > 50 { recentCaptures.removeFirst(recentCaptures.count - 50) }
    }

    /// Beside the capture's card, or in the card's corner of the screen
    /// when it has none.
    private func namePromptFrame(for capture: Capture, size: CGSize) -> CGRect {
        let card = quickAccess.isHidden ? nil : quickAccess.restingFrames[capture.id]
        let screen = card.flatMap { card in NSScreen.screens.first { $0.frame.intersects(card) } }
            ?? NSScreen.screen(for: capture.displayID) ?? NSScreen.main
        return OverlayLayout.promptFrame(size: size, beside: card, visibleFrame: screen.map(OverlayLayout.area) ?? .zero, side: settings.overlaySide)
    }

    /// The newest capture of this session whose file still exists, in its
    /// freshest form (an editor's, a thumbnail's or a pin's copy).
    func lastScreenshot() -> Capture? {
        freshSessionCaptures().reversed().first { FileManager.default.fileExists(atPath: $0.fileURL.path) }
    }

    /// This session's captures, oldest first, each in its freshest form:
    /// for Annotate Last Screenshot and the editor's Add Screenshot menu.
    func freshSessionCaptures() -> [Capture] {
        recentCaptures.map { liveCapture($0.id) ?? $0 }
    }

    /// The capture as an open editor or Trim window, a thumbnail (shown or
    /// restorable) or a pin has it.
    private func liveCapture(_ id: UUID) -> Capture? {
        editors[id]?.capture ?? openTrim(for: id)?.capture ?? quickAccess.capture(id: id) ?? pins.panels.first { $0.capture.id == id }?.capture
    }

    // MARK: Capture History

    func showCaptureHistory() { historyWindow.show() }

    /// Does `action` with a capture from the history. A capture still in use
    /// is used as it is; any other becomes one of this session's again.
    func perform(_ action: HistoryAction, on entry: HistoryEntry) {
        switch action {
        case .delete: return history.remove(entry.id)
        case .showInFinder:
            if let url = entry.savedURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return
        case .restore, .copy, .save, .annotate, .pin: break
        }
        do {
            if let name = entry.name { names.adopt(name, for: entry.id) }
            let live = liveCapture(entry.id).flatMap { FileManager.default.fileExists(atPath: $0.fileURL.path) ? $0 : nil }
            let capture = try live ?? history.capture(for: entry.id, into: store, displayID: Self.displayUnderPointer().id)
            switch action {
            case .restore: quickAccess.present(capture)
            case .copy: notices.show(.copy(worked: actions.copy(capture)))
            case .save:
                let asks = settings.saveButtonBehavior == .askEveryTime
                if let url = try (asks ? actions.saveAs(capture) : actions.save(capture)) {
                    captureDidSave(capture.saved(at: url))
                    Notice.saved([url]).map(notices.show)
                }
            case .annotate: annotate(capture)
            case .pin: pin(capture)
            case .delete, .showInFinder: break
            }
        } catch {
            errors.show(String(localized: .errorCaptureUnusable(error: error.localizedDescription)))
        }
    }

    /// Session captures and drag copies older than a day are removed at launch.
    private func purgeOldCaptures() {
        let store = self.store
        let log = self.log
        Task.detached(priority: .utility) {
            do {
                let removed = try store.purge(olderThan: 24 * 3600, now: Date())
                if removed > 0 { log.notice("purged \(removed) old captures") }
            } catch {
                log.error("purge failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    static func displayUnderPointer() -> (id: CGDirectDisplayID, frame: CGRect) {
        guard let screen = NSScreen.underPointer, let id = screen.displayID else {
            return (CGMainDisplayID(), CGDisplayBounds(CGMainDisplayID()))
        }
        return (id, screen.frame)
    }

    // MARK: CaptureHooks

    /// Opens the editor for this capture, or brings its open editor forward.
    func annotate(_ capture: Capture) {
        guard !capture.media.isRecording else { return }
        if let open = editors[capture.id] {
            open.show()
            return
        }
        do {
            let newest = editorOrder.last.flatMap { editors[$0]?.window?.frame }
            let controller = try EditorWindowController(capture: capture, registry: editorSessions, host: self,
                                                        shortcuts: editorShortcuts, settings: settings,
                                                        newestOpenEditor: newest, backgrounds: backgrounds,
                                                        wallpaper: SystemWallpaper())
            controller.onDone = { [weak self] capture in self?.editorDone(capture) }
            controller.sessionCaptures = { [weak self] in self?.freshSessionCaptures() ?? [] }
            controller.onClose = { [weak self] in
                guard let self else { return }
                self.editors[capture.id] = nil
                self.editorOrder.removeAll { $0 == capture.id }
                self.quickAccess.resumeAutoClose(capture.id)
                self.discardSessionIfUnused(capture.id)
            }
            editors[capture.id] = controller
            editorOrder.append(capture.id)
            controller.show()
        } catch {
            errors.show(String(localized: .errorCaptureNotEditable(error: error.localizedDescription)))
        }
    }

    /// Opens the Trim window for this video, or brings its open one forward.
    func trim(_ capture: Capture) {
        guard capture.media == .video else { return }
        if let open = openTrim(for: capture.id) { return open.show() }
        guard openingTrims.insert(capture.id).inserted else { return }
        Task {
            do {
                let controller = try await TrimWindowController(capture: capture, host: self, newestOpen: trims.last?.window?.frame)
                // Deleted meanwhile.
                guard openingTrims.remove(capture.id) != nil else { return }
                if let live = liveCapture(capture.id) { controller.captureWasSaved(live) }
                controller.isUploading = uploads?.isUploading(capture.id) ?? false
                controller.onDone = { [weak self] in self?.editorDone($0) }
                controller.onClose = { [weak self] in
                    self?.trims.removeAll { $0.capture.id == capture.id }
                    self?.quickAccess.resumeAutoClose(capture.id)
                }
                trims.append(controller)
                controller.show()
            } catch {
                guard openingTrims.remove(capture.id) != nil else { return }
                errors.show(String(localized: .errorRecordingNotTrimmable(error: error.localizedDescription)))
            }
        }
    }

    func isOpenInAnEditor(_ id: UUID) -> Bool { editors[id] != nil || openTrim(for: id) != nil }

    /// The open Trim window of a capture, if any.
    func openTrim(for id: UUID) -> TrimWindowController? {
        trims.first { $0.capture.id == id }
    }

    /// Back to the overlay with the thumbnail updated. An opened image that
    /// never had a thumbnail gets one.
    private func editorDone(_ capture: Capture) {
        if quickAccess.contains(id: capture.id) {
            quickAccess.update(capture)
        } else {
            quickAccess.present(capture)
        }
        pins.update(capture)
    }

    /// Forgets an editor session once nothing can reach its capture: no
    /// thumbnail (shown or restorable), no pin, no open editor.
    private func discardSessionIfUnused(_ id: UUID) {
        guard editors[id] == nil, !quickAccess.contains(id: id), !pins.isPinned(id: id) else { return }
        editorSessions.discard(id: id)
    }

    /// One capture saved from a thumbnail, a pin or the editor: every other
    /// holder of a copy takes the saved location.
    func captureDidSave(_ capture: Capture) {
        history.noteSaved(capture)
        editors[capture.id]?.captureWasSaved(capture)
        openTrim(for: capture.id)?.captureWasSaved(capture)
        quickAccess.adoptSavedLocation(of: capture)
        pins.adoptSavedLocation(of: capture)
    }

    /// The open editor of a capture, if any.
    func openEditor(for id: UUID) -> EditorWindowController? {
        editors[id]
    }

    /// Uploads the capture to the destination chosen in Settings and copies
    /// its link; its card, if it has one, shows how it goes. Every way an
    /// upload starts comes here: the card's button, ⌘U and menu item, the
    /// editor, and the after-capture settings. Not while its Trim window
    /// writes the recording: the upload would read the file as it is
    /// replaced. (After a recording, the upload starts before a Trim window
    /// can open.)
    func upload(_ capture: Capture) {
        guard isCloudAvailable else { return }
        guard openTrim(for: capture.id)?.isExporting != true else { return refuse(String(localized: .noticeTrimBeingSaved)) }
        uploads?.upload(capture)
    }

    /// Calls off the capture's upload, if one is under way.
    func cancelUpload(_ id: UUID) {
        uploads?.cancel(id: id)
    }

    /// How an upload goes, and how it ended: on the capture's card while a
    /// card on screen shows it. This is the one place that decides, as each
    /// status arrives. An end with no card on screen is told by a notice
    /// instead, and nothing of it is kept for a card; a card hidden meanwhile
    /// is idle again, so the end is told once. While it uploads, the status is
    /// kept for a card about to appear (an after-capture upload starts before
    /// its card is presented).
    private func showUploadStatus(_ status: CardStatus, for id: UUID) {
        openTrim(for: id)?.isUploading = uploads?.isUploading(id) ?? false
        switch status {
        case .done, .failed:
            guard !quickAccess.showsCard(for: id) else { return quickAccess.setStatus(status, for: id) }
            quickAccess.setStatus(.idle, for: id)
            Self.notice(for: status).map(notices.show)
        case .idle, .making, .uploading:
            quickAccess.setStatus(status, for: id)
        }
    }

    /// The notice for an upload's end: the card's words, under a title.
    static func notice(for status: CardStatus) -> Notice? {
        switch status {
        case .done(_, let isPublic):
            return .success(String(localized: .noticeLinkCopied), isPublic ? "" : String(localized: .noticeLinkPrivate))
        case .failed(let message):
            return .failure(String(localized: .noticeUploadFailed), message)
        case .idle, .making, .uploading:
            return nil
        }
    }

    /// Pins the capture. Its thumbnail, if it has one, stays where it is:
    /// closing the pin later (Esc, its close button) leaves the capture in
    /// reach.
    func pin(_ capture: Capture) {
        guard !capture.media.isRecording else { return }
        pins.pin(capture)
    }

    // MARK: Dock icon

    /// The app is a menu bar agent; it shows a Dock icon only while a regular
    /// window (settings, editor) is open. Call when such a window opens.
    func regularWindowDidOpen() {
        openRegularWindows += 1
        if openRegularWindows == 1 {
            ScreenPresence.setActivationPolicy(.regular)
        }
        ScreenPresence.activateApp()
    }

    /// Call when a regular window closes; the Dock icon hides after the last one.
    func regularWindowDidClose() {
        openRegularWindows = max(0, openRegularWindows - 1)
        if openRegularWindows == 0 {
            ScreenPresence.setActivationPolicy(.accessory)
        }
    }

    // MARK: Telling how it went

    /// Something asked for that cannot be done now: said aloud, and why.
    private func refuse(_ why: String) {
        beep()
        notices.show(.refused(why))
    }

    /// Settings › Shortcuts › Use System Default Shortcuts. False while macOS
    /// holds one of the keys, which the pane explains; those it lets go of,
    /// now or later, are told as they are taken.
    func takeSystemKeys() -> Bool {
        let hadNoneToTake = onboarding.areSystemKeysTaken
        let areTaken = onboarding.takeSystemKeys()
        if hadNoneToTake {
            notices.show(Notice(title: String(localized: .noticeShortcutsUnchanged), detail: String(localized: .noticeShortcutsUnchangedDetail),
                                role: .shortcutsTab, seconds: Notice.actionable))
        }
        return areTaken
    }

    static func notice(forTaken keys: [SystemScreenshotKey]) -> Notice {
        .success(String(localized: .noticeShortcutsUpdated), String(localized: .noticeShortcutsUpdatedDetail(keys: keys.map(\.label).formatted())))
    }

    // MARK: AppActions

    func allInOne() { startAllInOne() }
    func scrollingCapture() { Task { await coordinator.startScrolling() } }
    func captureArea() { startCapture(.area) }
    func captureAreaPrevious() { Task { await coordinator.startPreviousArea() } }
    var canCapturePreviousArea: Bool { coordinator.canCapturePreviousArea }
    func captureWindow() { startCapture(.window) }
    func captureFullscreen() { startCapture(.fullscreen) }
    func captureWithTimer() { startSelfTimer() }
    func toggleDesktopIcons() { desktopIcons.toggle() }
    var desktopIconsHidden: Bool { desktopIcons.isHidden }
    func recordScreen() {
        guard !scrollingFlow.isActive else { return refuse(String(localized: .noticeFinishScrollingFirst)) }
        guard !recordingFlow.stopIfRunning() else { return }
        Task { await coordinator.startRecording() }
    }
    var isRecording: Bool { recorder.state.isRunning }
    func togglePauseRecording() { recorder.togglePause() }
    func restartRecording() { Task { await recorder.restart() } }
    func captureText(lineBreaks: Bool?) { Task { await coordinator.startText(lineBreaks: lineBreaks) } }
    func captureArea(then action: AfterCaptureAction) {
        guard action != .upload || isCloudAvailable else { return }
        startCapture(.area, disposition: .shortcut(action, settings: settings))
    }

    var recentUploads: [RecentUpload] { isCloudAvailable && settings.showRecentUploads ? settings.recentUploads : [] }

    func copyLink(of upload: RecentUpload) {
        pasteboard.clearContents()
        pasteboard.setString(upload.link, forType: .string)
        notices.show(Notice(title: String(localized: .noticeLinkCopied), detail: upload.name, role: .upload))
    }

    func openLink(of upload: RecentUpload) {
        guard let url = URL(string: upload.link), url.scheme == "https" || url.scheme == "http" else { return beep() }
        NSWorkspace.shared.open(url)
    }

    func clearRecentUploads() { settings.recentUploads = [] }

    var canOpenFromClipboard: Bool { ImageImporter.hasImage(on: pasteboard) }

    func annotateFromClipboard() {
        do {
            guard let capture = try ImageImporter.importImage(from: pasteboard, into: store, displayID: Self.displayUnderPointer().id) else {
                refuse(String(localized: .noticeNoImageOnClipboard))
                return
            }
            annotate(capture)
        } catch {
            errors.show(error.localizedDescription)
        }
    }

    func pinLastScreenshot() {
        guard let capture = lastScreenshot() else { return refuse(String(localized: .noticeNoRecentScreenshot)) }
        pin(capture)
    }

    func annotateLastScreenshot() {
        guard let capture = lastScreenshot() else { return refuse(String(localized: .noticeNoRecentScreenshot)) }
        annotate(capture)
    }
    /// Copies a PNG or JPEG into the session folder and opens it in the
    /// editor, or opens a project.
    func openImage() {
        guard let url = ImageImporter.chooseFile(prompt: String(localized: .commonOpen), also: [ProjectFile.type]) else { return }
        if ProjectFile.isProject(url) {
            openProject(at: url)
            return
        }
        do {
            let capture = try ImageImporter.importImage(at: url, into: store, displayID: Self.displayUnderPointer().id)
            annotate(capture)
        } catch {
            errors.show(error.localizedDescription)
        }
    }

    /// Files opened from Finder, and links of the URL scheme.
    func open(files urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == URLCommand.scheme {
                run(urlCommand: url)
            } else if ProjectFile.isProject(url) {
                openProject(at: url)
            }
        }
    }

    func recognizeText(_ image: CGImage, lineBreaks: Bool?) {
        textCapture.begin(image, lineBreaks: lineBreaks)
    }

    private func extractText(from capture: Capture) {
        do {
            recognizeText(try PosterFrame.image(for: capture.fileURL, media: capture.media), lineBreaks: nil)
        } catch {
            errors.show(String(localized: .errorCaptureUnusable(error: error.localizedDescription)))
        }
    }

    /// A copy of the picture at `path` in the session folder, handed to `use`.
    func bringIn(_ path: String, _ use: (Capture) -> Void) {
        do {
            use(try ImageImporter.importImage(at: URL(fileURLWithPath: path), into: store, displayID: Self.displayUnderPointer().id))
        } catch {
            errors.show(error.localizedDescription)
        }
    }

    func showSettings(tab: SettingsTab?) {
        if let tab { settingsWindow.show(tab: tab) } else { settingsWindow.show() }
    }

    /// Opens a project: its picture as saved becomes a capture of this
    /// session, and the editor shows it with everything still editable.
    @discardableResult
    func openProject(at url: URL) -> EditorWindowController? {
        do {
            let project = try ProjectFile.read(url)
            let session = try project.open()
            let id = UUID()
            let file = store.newFileURL(id: id)
            try EditorExport.flatten(editor: session.editor, decoded: session.decoded, to: file)
            let size = session.editor.finalSize()
            let capture = Capture(id: id, fileURL: file, pixelSize: CGSize(width: Int(size.width), height: Int(size.height)),
                                  scale: session.decoded.scale, kind: .imported, screenRect: nil,
                                  displayID: Self.displayUnderPointer().id, createdAt: Date(), savedURL: nil)
            editorSessions.adopt(session.editor, decoded: session.decoded, for: id)
            annotate(capture)
            var pictures: [String: URL] = [:]
            for (image, data) in project.added {
                let picture = store.newFileURL(id: UUID())
                try data.write(to: picture)
                pictures[image] = picture
            }
            editors[id]?.adoptProject(at: url, pictures: pictures)
            return editors[id]
        } catch {
            errors.show(String(localized: .errorProjectNotOpened(name: url.lastPathComponent)))
            return nil
        }
    }

    func pinImageFromFile() {
        guard let url = ImageImporter.chooseFile(prompt: String(localized: .commonPin)) else { return }
        do {
            let capture = try ImageImporter.importImage(at: url, into: store, displayID: Self.displayUnderPointer().id)
            pins.pin(capture)
        } catch {
            errors.show(error.localizedDescription)
        }
    }
    func restoreRecentlyClosed() { quickAccess.restoreRecentlyClosed() }
    func closeAllOverlays() { quickAccess.closeAll() }
    func toggleOverlays() { quickAccess.toggleVisibility() }
    func saveAllOverlays() { quickAccess.saveAll() }
    func togglePinnedVisibility() { pins.toggleVisibility() }
    func closeAllPinned() { pins.closeAll() }
    func unlockAllPinned() { pins.unlockAll() }

    func showSettings() {
        settingsWindow.show()
    }

    func showAbout() {
        settingsWindow.show(tab: .about)
    }

    /// Settings on the Cloud tab, where Google Drive is connected.
    func showCloudSettings() {
        settingsWindow.show(tab: .cloud)
    }

    /// A capture needs the permission, or Settings › About asked for it: the
    /// guide opens at the permission step.
    func showPermissions() {
        onboarding.permissionNeeded()
        onboardingWindow.show()
    }

    func showWelcomeGuide() {
        onboarding.reopen()
        onboardingWindow.show()
    }

    // MARK: CapturePresenting

    /// A finished capture goes to the thumbnails.
    func present(_ capture: Capture) {
        quickAccess.present(capture)
    }
}

// MARK: TrimHost

extension AppEnvironment: TrimHost {
    func movieDidTrim(_ capture: Capture) { editorDidFlatten(capture) }

    func chooseDestination(for capture: Capture) -> URL? { actions.chooseDestination(for: capture) }

    func put(_ capture: Capture, at destination: URL) throws {
        try actions.put(capture, at: destination)
        Notice.saved([destination]).map(notices.show)
    }
}

// MARK: EditorHost

extension AppEnvironment: EditorHost {
    /// The history takes the new pixels in place of the old, if it has the
    /// capture at all.
    /// The card's menu changed the picture: an editor session made before
    /// would bring the old one back.
    func captureWasRewritten(_ capture: Capture) {
        editorSessions.discard(id: capture.id)
        if let index = recentCaptures.firstIndex(where: { $0.id == capture.id }) { recentCaptures[index] = capture }
        editorDidFlatten(capture)
    }

    func editorDidFlatten(_ capture: Capture) {
        if history.contains(capture.id) { history.record(capture) }
        quickAccess.update(capture)
        pins.update(capture)
    }

    func editorCopy(_ capture: Capture) {
        notices.show(.copy(worked: actions.copy(capture)))
    }

    func editorDidSaveProject(at url: URL) {
        Notice.saved([url]).map(notices.show)
    }

    func editorSave(_ capture: Capture, askingWhere: Bool) -> Capture? {
        do {
            let url: URL
            if askingWhere {
                guard let destination = actions.chooseDestination(for: capture, offeringProject: true) else { return nil }
                if ProjectFile.isProject(destination) {
                    editors[capture.id]?.writeProject(to: destination)
                    return nil
                }
                try actions.put(capture, at: destination)
                url = destination
            } else {
                guard let saved = try actions.save(capture) else { return nil }
                url = saved
            }
            let saved = capture.saved(at: url)
            quickAccess.update(saved)
            pins.adoptSavedLocation(of: saved)
            history.noteSaved(saved)
            Notice.saved([url]).map(notices.show)
            return saved
        } catch {
            errors.show(String(localized: .errorCaptureNotSaved(error: error.localizedDescription)))
            return nil
        }
    }

    func editorUpload(_ capture: Capture) {
        upload(capture)
    }

    func editorPin(_ capture: Capture) {
        pin(capture)
    }

    func editorDragCopy(_ capture: Capture) -> URL? {
        dragCopies.copy(capture, name: actions.exportName(for: capture), format: settings.fileFormat.fitting(capture.pixelSize))
    }

    func editorDragEnded(_ capture: Capture, succeeded: Bool) {
        dragCopies.dragEnded(capture.id, succeeded: succeeded)
    }

    func showError(_ message: String) {
        errors.show(message)
    }
}
