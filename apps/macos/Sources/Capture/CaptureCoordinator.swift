import AppKit
import os

enum SelectionMode {
    case area, window
}

enum SelectionResult: Equatable {
    /// `rect` and `screenFrame` are in global AppKit points.
    case area(rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect)
    case window(WindowInfo)
    case cancelled
}

/// The selection overlay.
@MainActor
protocol SelectionProviding: AnyObject {
    /// Shows the overlay immediately and returns once the user has chosen.
    func select(mode: SelectionMode) async -> SelectionResult
    /// An area only: there is no going over to picking a window.
    func selectArea() async -> SelectionResult
    /// Pictures of the displays to show instead of the live ones, before
    /// `select`; `dismiss` lets go of them.
    func freeze(_ images: [CGDirectDisplayID: CGImage])
    /// A recent picture of a display, for the magnifier.
    func showPixels(_ image: CGImage, of display: CGDirectDisplayID)
    /// May arrive after `select` has begun; window mode highlights nothing until then.
    func setWindows(_ windows: [WindowInfo])
    func dismiss()
    /// True while Control is held by a press that began after the overlay
    /// appeared (not the capture shortcut's own Control still held).
    var controlPressedSinceShown: Bool { get }
    /// Control as the mouse-up or click that ended the selection reported
    /// it; nil when the selection ended some other way. The event is the
    /// truth: by the time the caller resumes, the key may already be up.
    var controlDownAtEnd: Bool? { get }
    /// Every modifier as that same event reported it (Shift and Option
    /// change a window capture); nil when the selection ended another way.
    var modifiersAtEnd: NSEvent.ModifierFlags? { get }
}

extension SelectionProviding {
    func selectArea() async -> SelectionResult { await select(mode: .area) }
    func freeze(_ images: [CGDirectDisplayID: CGImage]) {}
    func showPixels(_ image: CGImage, of display: CGDirectDisplayID) {}
}

/// The quick-access overlay.
@MainActor
protocol CapturePresenting: AnyObject {
    func present(_ capture: Capture)
}

/// Everywhere a new capture can go besides the clipboard and a file.
@MainActor
protocol CaptureDestinations: CapturePresenting {
    /// Whether uploads work (see `AppEnvironment.isCloudAvailable`).
    var isCloudAvailable: Bool { get }
    func pin(_ capture: Capture)
    func annotate(_ capture: Capture)
    func upload(_ capture: Capture)
}

/// Scrolling Capture: the area, and its content stitched while it scrolls.
@MainActor
protocol ScrollingCapturing: AnyObject {
    /// Asks for the area on `display` unless there is one, and returns the
    /// picture with the display it is from; nil when the user left.
    func capture(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect)) async throws
        -> (image: CapturedImage, displayID: CGDirectDisplayID)?
}

@MainActor
protocol ErrorPresenting: AnyObject {
    func show(_ message: String)
}

/// Runs one capture from shortcut to thumbnail: permission check, selection,
/// capture, file, then the after-capture actions.
@MainActor
final class CaptureCoordinator {
    private let capturer: ScreenCapturer
    private let permission: ScreenCapturePermission
    private let permissionUI: PermissionPresenting
    private let selection: SelectionProviding
    private let presenter: CaptureDestinations
    private let sound: SoundPlaying
    private let errors: ErrorPresenting
    private let store: CaptureStore
    private let settings: AppSettings
    private let actions: CaptureActions
    private let currentDisplay: () -> (id: CGDirectDisplayID, frame: CGRect)
    /// Read at the moment the capture is taken; Control held means copy to
    /// the clipboard only (see `CaptureTrigger`).
    private let isControlDown: () -> Bool
    /// The last area on each display, for Capture Previous Area.
    private let lastSelections: LastSelectionStore
    /// The wallpaper behind window captures; nil takes every window
    /// capture as Transparent.
    private let wallpaper: WallpaperProviding?
    /// The display a window is on (most of it), for its wallpaper.
    private let windowDisplay: (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)?
    /// Modifiers now, when the selection did not report its own.
    private let modifierFlags: () -> NSEvent.ModifierFlags
    private let allInOne: AllInOneProviding?
    private let selfTimer: CountingDown?
    private let recording: RecordingFlowing?
    private let scrolling: ScrollingCapturing?
    private let snapshots: DisplaySnapshotting
    /// Takes a picture whose text is wanted, and whether to keep its line
    /// breaks (nil: as set).
    private let recognizeText: ((CGImage, Bool?) -> Void)?
    /// Asks for the name of a new capture, when that is on.
    private let namePrompt: NamePrompting?
    private let allDisplays: () -> [CGDirectDisplayID]
    /// How long Freeze screen waits for the displays' pictures.
    private let freezeLimit: @MainActor () async -> Void
    /// Between two pictures for the magnifier.
    private let refreshDelay: @MainActor () async -> Void
    private let log = Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "capture")
    private var inFlight = false
    /// Hears of every finished capture, before its after-capture actions,
    /// which `CaptureDisposition` says.
    var onCaptured: ((Capture, CaptureDisposition) -> Void)?
    /// Hears where the after-capture Save put it.
    /// The Background preset for a screenshot of a display; nil for none.
    private let backgroundPreset: @MainActor (CGDirectDisplayID) -> PresetBackdrop?
    /// The height of a display's camera housing, in points.
    private let notchInset: @MainActor (CGDirectDisplayID) -> CGFloat
    var onSaved: ((Capture) -> Void)?
    /// Called when a capture was saved, copied or both and nothing on screen
    /// shows it: where the file went, and whether the copy worked (nil: none
    /// was wanted).
    var onUnseen: ((_ file: URL?, _ copied: Bool?) -> Void)?
    /// The window in front as a capture begins, for the capture's name.
    var frontWindow: () -> CaptureSource? = { nil }
    /// Of the capture being taken.
    private var source: CaptureSource?

    init(capturer: ScreenCapturer, permission: ScreenCapturePermission, permissionUI: PermissionPresenting,
         selection: SelectionProviding, presenter: CaptureDestinations, errors: ErrorPresenting,
         store: CaptureStore, settings: AppSettings, actions: CaptureActions,
         currentDisplay: @escaping () -> (id: CGDirectDisplayID, frame: CGRect),
         isControlDown: @escaping () -> Bool = { NSEvent.modifierFlags.contains(.control) },
         displays: DisplayIdentifying = SystemDisplays(),
         sound: SoundPlaying? = nil,
         wallpaper: WallpaperProviding? = nil,
         windowDisplay: @escaping (CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? = CaptureCoordinator.displayContaining,
         modifierFlags: @escaping () -> NSEvent.ModifierFlags = { NSEvent.modifierFlags },
         allInOne: AllInOneProviding? = nil,
         selfTimer: CountingDown? = nil,
         recording: RecordingFlowing? = nil,
         scrolling: ScrollingCapturing? = nil,
         snapshots: DisplaySnapshotting? = nil,
         notchInset: @escaping @MainActor (CGDirectDisplayID) -> CGFloat = { NotchCrop.inset(of: $0) },
         backgroundPreset: @escaping @MainActor (CGDirectDisplayID) -> PresetBackdrop? = { _ in nil },
         recognizeText: ((CGImage, Bool?) -> Void)? = nil,
         namePrompt: NamePrompting? = nil,
         allDisplays: @escaping () -> [CGDirectDisplayID] = { NSScreen.screens.compactMap(\.displayID) },
         freezeLimit: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .milliseconds(150)) },
         refreshDelay: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(1)) }) {
        self.notchInset = notchInset
        self.backgroundPreset = backgroundPreset
        self.capturer = capturer
        self.permission = permission
        self.permissionUI = permissionUI
        self.selection = selection
        self.presenter = presenter
        self.errors = errors
        self.store = store
        self.settings = settings
        self.actions = actions
        self.currentDisplay = currentDisplay
        self.isControlDown = isControlDown
        lastSelections = LastSelectionStore(settings: settings, displays: displays)
        self.sound = sound ?? SoundPlayer()
        self.wallpaper = wallpaper
        self.windowDisplay = windowDisplay
        self.modifierFlags = modifierFlags
        self.allInOne = allInOne
        self.selfTimer = selfTimer
        self.recording = recording
        self.scrolling = scrolling
        self.snapshots = snapshots ?? CapturerSnapshots(capturer: capturer)
        self.recognizeText = recognizeText
        self.namePrompt = namePrompt
        self.allDisplays = allDisplays
        self.freezeLimit = freezeLimit
        self.refreshDelay = refreshDelay
    }

    /// The screen holding most of `rect` (global AppKit points).
    static func displayContaining(_ rect: CGRect) -> (id: CGDirectDisplayID, frame: CGRect)? {
        let best = NSScreen.screens.max { a, b in
            let x = a.frame.intersection(rect), y = b.frame.intersection(rect)
            return x.width * x.height < y.width * y.height
        }
        guard let best, let id = best.displayID, best.frame.intersects(rect) else { return nil }
        return (id, best.frame)
    }

    /// True when there is a previous area, its display is connected and the
    /// area still fits it.
    var canCapturePreviousArea: Bool { lastSelections.newest() != nil }

    /// Captures the last area again, with no overlay. Does nothing when there
    /// is none or its display is gone.
    func startPreviousArea(trigger: CaptureTrigger = .menu, disposition: CaptureDisposition = .settings) async {
        guard !inFlight, let (local, global, displayID) = lastSelections.newest() else { return }
        let copyOnly = trigger.isCopyOnly(controlDown: isControlDown(), pressedAfterOverlay: false)
        await run {
            let image = try await capturer.captureRect(local, displayID: displayID, showsCursor: false)
            shutter()
            let capture = try await writeFile(image, kind: .area, screenRect: global, displayID: displayID, onPreset: true)
            afterCapture(capture, disposition: copyOnly ? .only(.copy) : disposition)
        }
    }

    /// Ignores a second call while one is in flight. `trigger` decides what
    /// holding Control means (Control held: copy only, whatever
    /// `disposition` says).
    func start(_ kind: CaptureKind, trigger: CaptureTrigger = .menu, disposition: CaptureDisposition = .settings,
               on display: (id: CGDirectDisplayID, frame: CGRect)? = nil) async {
        await run {
            guard let (image, screenRect, displayID, copyOnly, onPreset) = try await takeImage(kind, trigger: trigger, on: display) else { return }
            shutter()
            let capture = try await writeFile(image, kind: kind, screenRect: screenRect, displayID: displayID, onPreset: onPreset)
            afterCapture(capture, disposition: copyOnly ? .only(.copy) : disposition)
        }
    }

    /// nil when the user cancelled the selection. `copyOnly` is whether
    /// Control, as `trigger` reads it, was down when the capture was taken;
    /// `onPreset` whether it goes on the Background preset (Shift as the
    /// selection ends skips it once).
    /// An area that is already known, taken with no overlay.
    func startArea(_ area: ChosenArea, disposition: CaptureDisposition = .settings) async {
        await run {
            let image = try await capturer.captureRect(Geometry.displayLocalRect(fromGlobal: area.rect, screenFrame: area.screenFrame),
                                                       displayID: area.displayID, showsCursor: false)
            lastSelections.remember(area.rect, display: area.displayID, screenFrame: area.screenFrame)
            shutter()
            let capture = try await writeFile(image, kind: .area, screenRect: area.rect, displayID: area.displayID, onPreset: true)
            afterCapture(capture, disposition: disposition)
        }
    }

    private func takeImage(_ kind: CaptureKind, trigger: CaptureTrigger,
                           on wanted: (id: CGDirectDisplayID, frame: CGRect)?) async throws
        -> (CapturedImage, CGRect?, CGDirectDisplayID, copyOnly: Bool, onPreset: Bool)? {
        switch kind {
        case .imported, .recording:
            return nil                                   // not taken here
        case .fullscreen:
            let copyOnly = trigger.isCopyOnly(controlDown: isControlDown(), pressedAfterOverlay: false)
            let display = wanted ?? currentDisplay()
            let image = try await capturer.captureDisplay(display.id, showsCursor: settings.showCursorInFullscreen)
            return (NotchCrop.apply(image, inset: notchInset(display.id)), nil, display.id, copyOnly, true)

        case .area, .window:
            let frozen = await freezeScreen()
            // The overlay goes up first; the window list and the magnifier's
            // pixels follow when ready.
            let windowsTask = listWindows()
            let pixelsTask = kind == .area ? showPixels(except: Set(frozen.keys)) : nil
            let result = await selection.select(mode: kind == .area ? .area : .window)
            let (copyOnly, flags) = endOfSelection(trigger)
            windowsTask.cancel()
            pixelsTask?.cancel()
            // Every path out of `select` takes the overlay down, before any
            // capture work, so a failure never leaves it on screen.
            selection.dismiss()

            switch result {
            case .cancelled:
                return nil
            case let .area(rect, displayID, screenFrame):
                let image = try await takeArea(rect, displayID: displayID, screenFrame: screenFrame, frozen: frozen)
                lastSelections.remember(rect, display: displayID, screenFrame: screenFrame)
                return (image, rect, displayID, copyOnly, !flags.contains(.shift))
            case let .window(window):
                source = CaptureSource(window: window)
                return (try await takeWindow(window, flags: flags, frozen: frozen), nil, currentDisplay().id, copyOnly,
                        !flags.contains(.shift))
            }
        }
    }

    /// Option drops the shadow and Shift the wallpaper, for this capture
    /// only; Control keeps its copy-only meaning. A Background preset takes
    /// the wallpaper's place.
    ///
    /// On a frozen display the window is cut out of its picture, as it was
    /// seen: no shadow, and with whatever was in front of it.
    private func takeWindow(_ window: WindowInfo, flags: NSEvent.ModifierFlags,
                            frozen: [CGDirectDisplayID: CGImage]) async throws -> CapturedImage {
        let image: CapturedImage
        if let display = windowDisplay(window.frame), let picture = frozen[display.id],
           let piece = DisplaySnapshot.crop(picture, to: window.frame, screenFrame: display.frame) {
            image = piece
        } else {
            let shadow = settings.windowShadow && !flags.contains(.option)
            image = try await capturer.captureWindow(window.id, includeShadow: shadow)
        }
        guard settings.windowBackground == .wallpaper && !flags.contains(.shift),
              backgroundPreset(currentDisplay().id) == nil else { return image }
        return await onWallpaper(image, window: window)
    }

    /// An area, from its display's frozen picture when there is one.
    private func takeArea(_ rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect,
                          frozen: [CGDirectDisplayID: CGImage]) async throws -> CapturedImage {
        if let picture = frozen[displayID], let piece = DisplaySnapshot.crop(picture, to: rect, screenFrame: screenFrame) { return piece }
        return try await capturer.captureRect(Geometry.displayLocalRect(fromGlobal: rect, screenFrame: screenFrame), displayID: displayID,
                                              showsCursor: false)
    }

    // MARK: Freeze screen and magnifier

    /// With Freeze screen on, a picture of every display that gave one in
    /// time, handed to the overlay; the others stay live.
    private func freezeScreen() async -> [CGDirectDisplayID: CGImage] {
        guard settings.freezeScreen else { return [:] }
        let images = await DisplaySnapshot.take(allDisplays(), from: snapshots, limit: freezeLimit)
        selection.freeze(images)
        return images
    }

    /// Keeps the magnifier's pixels of the displays that are not frozen
    /// recent until cancelled: all of them at first, then the one with the
    /// pointer. nil when the magnifier is off.
    private func showPixels(except frozen: Set<CGDirectDisplayID>) -> Task<Void, Never>? {
        guard settings.showMagnifier, settings.crosshairMode != .disabled else { return nil }
        return Task { [snapshots, selection, allDisplays, currentDisplay, refreshDelay] in
            var wanted = allDisplays()
            while !Task.isCancelled {
                for display in wanted where !frozen.contains(display) {
                    guard let image = try? await snapshots.snapshot(display), !Task.isCancelled else { continue }
                    selection.showPixels(image, of: display)
                }
                await refreshDelay()
                wanted = [currentDisplay().id]
            }
        }
    }

    // MARK: All-In-One

    /// The adjustable selection with its panels, on the display under the
    /// pointer; then what the user chose to do with it.
    func startAllInOne(trigger: CaptureTrigger = .menu, from start: CGRect? = nil) async {
        guard let allInOne else { return }
        await run {
            let display = currentDisplay()
            let remembered = settings.rememberAllInOneSelection ? lastSelections.rect(for: display.id, screenFrame: display.frame) : nil
            let frozen = await freezeScreen()
            let windowsTask = listWindows()
            let (result, chosen) = await allInOne.choose(from: start ?? remembered ?? SelectionModel.defaultRect(in: display.frame),
                                                         displayID: display.id, screenFrame: display.frame)
            windowsTask.cancel()
            let (copyOnly, flags) = endOfSelection(trigger)
            // A scrolling capture takes the overlay down itself, once its own
            // is up: the screen does not flash.
            if result == .scrolling, let chosen {
                defer { selection.dismiss() }
                lastSelections.remember(chosen.rect, display: chosen.displayID, screenFrame: chosen.screenFrame)
                return try await scroll(from: chosen, on: (chosen.displayID, chosen.screenFrame), copyOnly: copyOnly)
            }
            selection.dismiss()
            guard let chosen else { return }
            if result == .recording { return await openRecording(from: chosen, on: (chosen.displayID, chosen.screenFrame)) }
            if result == .timer {
                return try await captureAfterCountdown(chosen.rect, displayID: chosen.displayID, screenFrame: chosen.screenFrame,
                                                       copyOnly: copyOnly, onPreset: !flags.contains(.shift))
            }

            var disposition: CaptureDisposition = copyOnly ? .only(.copy) : .settings
            var image: CapturedImage
            let kind: CaptureKind
            var screenRect: CGRect?, displayID = chosen.displayID
            switch result {
            case .cancelled, .timer, .recording, .scrolling:
                return
            case .text:
                let picture = try await takeArea(chosen.rect, displayID: chosen.displayID, screenFrame: chosen.screenFrame, frozen: frozen)
                lastSelections.remember(chosen.rect, display: chosen.displayID, screenFrame: chosen.screenFrame)
                shutter()
                recognizeText?(picture.image, nil)
                return
            case .area, .copy:
                (kind, screenRect) = (.area, chosen.rect)
                image = try await takeArea(chosen.rect, displayID: chosen.displayID, screenFrame: chosen.screenFrame, frozen: frozen)
                if result == .copy { disposition = .only(.copy) }
            case .fullscreen:
                kind = .fullscreen
                if let picture = frozen[chosen.displayID] {
                    image = CapturedImage(image: picture, scale: CGFloat(picture.width) / chosen.screenFrame.width)
                } else {
                    image = try await capturer.captureDisplay(chosen.displayID, showsCursor: settings.showCursorInFullscreen)
                }
                image = NotchCrop.apply(image, inset: notchInset(chosen.displayID))
            case .window(let window):
                kind = .window
                image = try await takeWindow(window, flags: flags, frozen: frozen)
                displayID = currentDisplay().id
            }
            lastSelections.remember(chosen.rect, display: chosen.displayID, screenFrame: chosen.screenFrame)
            shutter()
            let capture = try await writeFile(image, kind: kind, screenRect: screenRect, displayID: displayID,
                                              onPreset: !flags.contains(.shift))
            afterCapture(capture, disposition: disposition)
        }
    }

    // MARK: Capture Text

    /// An area whose text goes to the clipboard. The picture is handed over
    /// as it is: no file, no after-capture actions, and another capture can
    /// begin while it is being read.
    func startText(lineBreaks: Bool? = nil, area: ChosenArea? = nil) async {
        await run {
            if let area {
                let picture = try await takeArea(area.rect, displayID: area.displayID, screenFrame: area.screenFrame, frozen: [:])
                shutter()
                recognizeText?(picture.image, lineBreaks)
                return
            }
            let frozen = await freezeScreen()
            let pixelsTask = showPixels(except: Set(frozen.keys))
            let result = await selection.selectArea()
            pixelsTask?.cancel()
            selection.dismiss()
            guard case let .area(rect, displayID, screenFrame) = result else { return }
            let picture = try await takeArea(rect, displayID: displayID, screenFrame: screenFrame, frozen: frozen)
            shutter()
            recognizeText?(picture.image, lineBreaks)
        }
    }

    // MARK: Recording

    /// Choosing what to record, up to the recording's beginning. Captures
    /// are ignored until then, and can be taken while it goes on.
    func startRecording(from area: ChosenArea? = nil) async {
        await run { await openRecording(from: area, on: area.map { ($0.displayID, $0.screenFrame) } ?? currentDisplay()) }
    }

    private func openRecording(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect)) async {
        let windowsTask = listWindows()
        await recording?.open(from: area, on: display)
        windowsTask.cancel()
    }

    // MARK: Scrolling Capture

    /// From the area to the thumbnail. Other captures are ignored until it is
    /// over.
    func startScrolling(from area: ChosenArea? = nil) async {
        await run { try await scroll(from: area, on: area.map { ($0.displayID, $0.screenFrame) } ?? currentDisplay()) }
    }

    private func scroll(from area: ChosenArea?, on display: (id: CGDirectDisplayID, frame: CGRect), copyOnly: Bool = false) async throws {
        guard let (image, displayID) = try await scrolling?.capture(from: area, on: display) else { return }
        shutter()
        // No place on the screen has its size any more.
        let capture = try await writeFile(image, kind: .area, screenRect: nil, displayID: displayID)
        afterCapture(capture, disposition: copyOnly ? .only(.copy) : .settings)
    }

    // MARK: Self-Timer

    /// An area selection, then a countdown, then the capture of that area.
    /// Other captures are ignored until it is over.
    func startSelfTimer(trigger: CaptureTrigger = .menu, area: ChosenArea? = nil,
                        disposition: CaptureDisposition = .settings) async {
        await run {
            // One that is already known counts down at once.
            if let area {
                return try await captureAfterCountdown(area.rect, displayID: area.displayID, screenFrame: area.screenFrame,
                                                       copyOnly: false, onPreset: true, disposition: disposition)
            }
            let pixelsTask = showPixels(except: [])
            let result = await selection.selectArea()
            pixelsTask?.cancel()
            let (copyOnly, flags) = endOfSelection(trigger)
            selection.dismiss()
            guard case let .area(rect, displayID, screenFrame) = result else { return }
            try await captureAfterCountdown(rect, displayID: displayID, screenFrame: screenFrame, copyOnly: copyOnly,
                                            onPreset: !flags.contains(.shift), disposition: disposition)
        }
    }

    private func captureAfterCountdown(_ rect: CGRect, displayID: CGDirectDisplayID, screenFrame: CGRect, copyOnly: Bool,
                                       onPreset: Bool, disposition: CaptureDisposition = .settings) async throws {
        guard let selfTimer, let (area, frame) = await selfTimer.countDown(settings.selfTimerInterval.seconds, area: rect,
                                                                           displayID: displayID, screenFrame: screenFrame) else { return }
        let image = try await capturer.captureRect(Geometry.displayLocalRect(fromGlobal: area, screenFrame: frame), displayID: displayID,
                                                   showsCursor: settings.showCursorInFullscreen)
        lastSelections.remember(area, display: displayID, screenFrame: frame)
        shutter()
        let capture = try await writeFile(image, kind: .area, screenRect: area, displayID: displayID, onPreset: onPreset)
        afterCapture(capture, disposition: copyOnly ? .only(.copy) : disposition)
    }

    /// The window list, handed to the overlay when it arrives.
    private func listWindows() -> Task<Void, Never> {
        Task { [capturer, selection] in
            guard let windows = try? await capturer.windows(), !Task.isCancelled else { return }
            selection.setWindows(windows)
        }
    }

    /// Whether the event that ended the selection asks for a copy only, and
    /// its modifiers. That event is the moment, not when we resume.
    private func endOfSelection(_ trigger: CaptureTrigger) -> (copyOnly: Bool, flags: NSEvent.ModifierFlags) {
        (trigger.isCopyOnly(controlDown: selection.controlDownAtEnd ?? isControlDown(),
                            pressedAfterOverlay: selection.controlPressedSinceShown),
         selection.modifiersAtEnd ?? modifierFlags())
    }

    /// Runs one capture: ignored while another is in flight, the guide when
    /// the permission is missing, an alert when it fails.
    private func run(_ capture: () async throws -> Void) async {
        guard !inFlight else { return }
        inFlight = true
        defer { inFlight = false }
        guard permission.isGranted else {
            permissionUI.showPermissions()
            return
        }
        source = frontWindow()
        do {
            try await capture()
        } catch CaptureError.permissionDenied {
            permissionUI.showPermissions()
        } catch {
            log.error("capture failed: \(error.localizedDescription, privacy: .public)")
            errors.show(error.localizedDescription)
        }
    }

    private func writeFile(_ captured: CapturedImage, kind: CaptureKind, screenRect: CGRect?, displayID: CGDirectDisplayID,
                           onPreset: Bool = false) async throws -> Capture {
        let id = UUID()
        let url = store.newFileURL(id: id)
        let options = PostProcessOptions(settings: settings)
        let raw = captured.image
        let rawScale = captured.scale
        let backdrop = onPreset ? backgroundPreset(displayID) : nil
        let log = log
        // Scaling, colour conversion and PNG encoding of a large display can
        // take a while; keep them off the main thread. The pixels are final
        // from here on: thumbnail, editor, pin and exports all read this file.
        let (image, scale) = try await Task.detached(priority: .userInitiated) { () throws -> (CGImage, CGFloat) in
            var processed = CapturePostProcessor.process(CapturedImage(image: raw, scale: rawScale), options)
            if let backdrop {
                // A background that cannot be drawn never costs the capture.
                do {
                    processed = try backdrop.applied(to: processed)
                } catch {
                    log.error("background preset not applied: \(error.localizedDescription, privacy: .public)")
                }
            }
            try ImageFileWriter.writePNG(processed.image, scale: processed.scale, to: url)
            return (processed.image, processed.scale)
        }.value
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: image.width, height: image.height), scale: scale,
                       kind: kind, screenRect: screenRect, displayID: displayID, createdAt: Date(), savedURL: nil, source: source)
    }

    /// The window capture centred on the wallpaper behind it, with the
    /// padding on every side. Any failure gives the capture back as it is
    /// (Transparent), with no error shown.
    private func onWallpaper(_ captured: CapturedImage, window: WindowInfo) async -> CapturedImage {
        guard let wallpaper, let display = windowDisplay(window.frame) else { return captured }
        do {
            let picture = try await wallpaper.wallpaper(for: display.id, scale: captured.scale)
            let padding = settings.windowPaddingPoints
            let local = Geometry.displayLocalRect(fromGlobal: window.frame, screenFrame: display.frame)
            let windowImage = captured.image, scale = captured.scale
            let size = CGSize(width: CGFloat(windowImage.width) / scale + padding * 2,
                              height: CGFloat(windowImage.height) / scale + padding * 2)
            let displaySize = display.frame.size
            let composed = await Task.detached(priority: .userInitiated) { () -> CGImage in
                let rect = WindowBackdrop.cropRect(around: local, size: size, displaySize: displaySize)
                let piece = WindowBackdrop.crop(picture, to: rect, displaySize: displaySize)
                return WindowBackdrop.compose(window: windowImage, wallpaper: piece, padding: padding, scale: scale)
            }.value
            return CapturedImage(image: composed, scale: scale)
        } catch {
            log.error("wallpaper unavailable, capture kept transparent: \(error.localizedDescription, privacy: .public)")
            return captured
        }
    }

    /// The shutter, once per capture, as the image is taken.
    private func shutter() {
        guard settings.playSounds else { return }
        sound.play(settings.shutterSound)
    }

    /// Runs the after-capture actions in a fixed order: Save (so the
    /// thumbnail knows where the file went), Copy, Upload, then exactly one
    /// of Pin (which takes the thumbnail's place) or the thumbnail. Annotate
    /// opens the editor as well, whatever else runs. When the name is asked
    /// for, Save waits for it, and nothing else does.
    private func afterCapture(_ capture: Capture, disposition: CaptureDisposition) {
        // A name still being typed belongs to the capture before this one.
        namePrompt?.finish(nil, isSaving: false)
        let name = actions.names.name(for: capture)
        onCaptured?(capture, disposition)
        let cloud = presenter.isCloudAvailable
        let wanted: Set<AfterCaptureAction>
        switch disposition {
        case .settings: wanted = AfterCaptureAction.checked(in: settings, isCloudAvailable: cloud)
        case .only(let action): wanted = [action]
        case .also(let action): wanted = AfterCaptureAction.checked(in: settings, isCloudAvailable: cloud).union([action])
        }
        var capture = capture
        // One that is only copied has no use for a name.
        let asks = settings.askForNameAfterCapture && namePrompt != nil && !wanted.subtracting([.copy]).isEmpty
        if wanted.contains(.save) && !asks { capture = save(capture) }
        let copied = wanted.contains(.copy) ? actions.copy(capture) : nil
        if wanted.contains(.upload) && cloud {
            presenter.upload(capture)
        }
        if wanted.contains(.pin) {
            presenter.pin(capture)
        } else if wanted.contains(.showOverlay) {
            presenter.present(capture)
        }
        if wanted.contains(.annotate) {
            presenter.annotate(capture)
        }
        // An upload tells its own end.
        let isSeen = !wanted.isDisjoint(with: [.showOverlay, .pin, .annotate]) || wanted.contains(.upload) && cloud
        if asks {
            namePrompt?.ask(capture, suggested: name) { [weak self] answer in
                guard let self else { return }
                if let name = answer.name { self.actions.names.rename(capture.id, to: name) }
                guard wanted.contains(.save) && !answer.isBeingSaved else { return }
                let saved = self.save(capture)
                if !isSeen { self.onUnseen?(saved.savedURL, copied) }
            }
        } else if !isSeen {
            onUnseen?(capture.savedURL, copied)
        }
    }

    /// The after-capture Save: the capture with where it went.
    func save(_ capture: Capture) -> Capture {
        do {
            guard let url = try actions.save(capture) else { return capture }
            let saved = capture.saved(at: url)
            onSaved?(saved)
            return saved
        } catch {
            errors.show(String(localized: .errorCaptureNotSaved(error: error.localizedDescription)))
            return capture
        }
    }
}
