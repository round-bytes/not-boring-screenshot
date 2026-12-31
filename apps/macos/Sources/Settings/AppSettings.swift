import Combine
import CoreGraphics
import Foundation

/// User preferences. Each property writes through to `UserDefaults` on change,
/// under a key equal to the property name.
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults
    /// The store these settings live in, for other stores kept beside them.
    var userDefaults: UserDefaults { defaults }

    @Published var showOverlayAfterCapture: Bool { didSet { defaults.set(showOverlayAfterCapture, forKey: Key.showOverlayAfterCapture) } }
    @Published var copyAfterCapture: Bool { didSet { defaults.set(copyAfterCapture, forKey: Key.copyAfterCapture) } }
    @Published var saveAfterCapture: Bool { didSet { defaults.set(saveAfterCapture, forKey: Key.saveAfterCapture) } }
    // The same for recordings, which the other actions have nothing for.
    @Published var showOverlayAfterRecording: Bool { didSet { defaults.set(showOverlayAfterRecording, forKey: Key.showOverlayAfterRecording) } }
    @Published var copyAfterRecording: Bool { didSet { defaults.set(copyAfterRecording, forKey: Key.copyAfterRecording) } }
    @Published var saveAfterRecording: Bool { didSet { defaults.set(saveAfterRecording, forKey: Key.saveAfterRecording) } }
    /// Only for recordings: a video opens in the Trim window.
    @Published var openVideoEditorAfterRecording: Bool {
        didSet { defaults.set(openVideoEditorAfterRecording, forKey: Key.openVideoEditorAfterRecording) }
    }
    @Published var saveFolder: URL { didSet { defaults.set(saveFolder.path, forKey: Key.saveFolder) } }
    @Published var overlaySide: OverlaySide { didSet { defaults.set(overlaySide.rawValue, forKey: Key.overlaySide) } }
    @Published var windowShadow: Bool { didSet { defaults.set(windowShadow, forKey: Key.windowShadow) } }
    @Published var showCursorInFullscreen: Bool { didSet { defaults.set(showCursorInFullscreen, forKey: Key.showCursorInFullscreen) } }

    // MARK: General
    @Published var playSounds: Bool { didSet { defaults.set(playSounds, forKey: Key.playSounds) } }
    @Published var shutterSound: ShutterSound { didSet { defaults.set(shutterSound.rawValue, forKey: Key.shutterSound) } }
    @Published var showMenuBarIcon: Bool { didSet { defaults.set(showMenuBarIcon, forKey: Key.showMenuBarIcon) } }
    @Published var annotateAfterCapture: Bool { didSet { defaults.set(annotateAfterCapture, forKey: Key.annotateAfterCapture) } }
    @Published var pinAfterCapture: Bool { didSet { defaults.set(pinAfterCapture, forKey: Key.pinAfterCapture) } }
    /// Ignored while cloud upload is unavailable.
    @Published var uploadAfterCapture: Bool { didSet { defaults.set(uploadAfterCapture, forKey: Key.uploadAfterCapture) } }

    // MARK: Uploads
    /// As it is, or smaller.
    @Published var uploadQuality: UploadQuality { didSet { defaults.set(uploadQuality.rawValue, forKey: Key.uploadQuality) } }
    /// The link is on the clipboard before the file is sent.
    @Published var copyLinkWhenUploadStarts: Bool { didSet { defaults.set(copyLinkWhenUploadStarts, forKey: Key.copyLinkWhenUploadStarts) } }
    @Published var showRecentUploads: Bool { didSet { defaults.set(showRecentUploads, forKey: Key.showRecentUploads) } }
    /// The Google Drive folder uploads go into.
    @Published private(set) var driveFolder: String { didSet { defaults.set(driveFolder, forKey: Key.driveFolder) } }
    /// The ones the user made up, newest first.
    @Published private(set) var ownDriveFolders: [String] { didSet { defaults.set(ownDriveFolders, forKey: Key.ownDriveFolders) } }
    /// Newest first.
    @Published var recentUploads: [RecentUpload] { didSet { defaults.set(try? JSONEncoder().encode(recentUploads), forKey: Key.recentUploads) } }
    /// A "Capture Area & …" shortcut does only what it says, without what
    /// After capture says.
    @Published var ignoreAfterCaptureInActionShortcuts: Bool {
        didSet { defaults.set(ignoreAfterCaptureInActionShortcuts, forKey: Key.ignoreAfterCaptureInActionShortcuts) }
    }
    /// The Google client ID entered in Settings; while that is empty, the one
    /// the build supplies (`NBSGoogleClientID` in Info.plist). Always without
    /// surrounding spaces. Setting the build's own ID, or nothing, stores
    /// nothing, so a later build's ID takes over. The client secret is never
    /// kept here: see `GoogleCredentials`.
    var googleClientID: String {
        get {
            let entered = enteredGoogleClientID.trimmingCharacters(in: .whitespacesAndNewlines)
            return entered.isEmpty ? bundledGoogleClientID : entered
        }
        set {
            let entered = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            enteredGoogleClientID = entered == bundledGoogleClientID ? "" : entered
        }
    }
    @Published private var enteredGoogleClientID: String {
        didSet { defaults.set(enteredGoogleClientID, forKey: Key.googleClientID) }
    }
    private let bundledGoogleClientID: String
    /// Google Drive uploads are readable by anyone with the link.
    @Published var sharePublicly: Bool { didSet { defaults.set(sharePublicly, forKey: Key.sharePublicly) } }
    /// Ignored while cloud upload is unavailable.
    @Published var uploadAfterRecording: Bool { didSet { defaults.set(uploadAfterRecording, forKey: Key.uploadAfterRecording) } }

    // MARK: Desktop icons
    @Published var hideDesktopIconsWhileCapturing: Bool {
        didSet { defaults.set(hideDesktopIconsWhileCapturing, forKey: Key.hideDesktopIconsWhileCapturing) }
    }
    /// What Hide Desktop Icons puts over them.
    @Published var desktopCover: DesktopCover { didSet { defaults.set(desktopCover.rawValue, forKey: Key.desktopCover) } }
    @Published var desktopCoverImage: URL? { didSet { defaults.set(desktopCoverImage?.path, forKey: Key.desktopCoverImage) } }
    /// "#RRGGBB"; see `HexColor`.
    @Published var desktopCoverColor: String { didSet { defaults.set(desktopCoverColor, forKey: Key.desktopCoverColor) } }
    /// Off, the cover follows the wallpaper of the space shown.
    @Published var keepCoverAcrossSpaces: Bool { didSet { defaults.set(keepCoverAcrossSpaces, forKey: Key.keepCoverAcrossSpaces) } }

    // MARK: Wallpaper (window captures)
    @Published var windowBackground: WindowBackground { didSet { defaults.set(windowBackground.rawValue, forKey: Key.windowBackground) } }
    /// 0…1; see `windowPaddingPoints`.
    @Published var windowPadding: Double { didSet { defaults.set(windowPadding, forKey: Key.windowPadding) } }

    // MARK: Quick Access
    @Published var moveOverlayToActiveScreen: Bool { didSet { defaults.set(moveOverlayToActiveScreen, forKey: Key.moveOverlayToActiveScreen) } }
    /// 0…4; see `overlayScale`.
    @Published var overlaySize: Int { didSet { defaults.set(overlaySize, forKey: Key.overlaySize) } }
    @Published var autoCloseEnabled: Bool { didSet { defaults.set(autoCloseEnabled, forKey: Key.autoCloseEnabled) } }
    @Published var autoCloseAction: AutoCloseAction { didSet { defaults.set(autoCloseAction.rawValue, forKey: Key.autoCloseAction) } }
    @Published var autoCloseInterval: AutoCloseInterval { didSet { defaults.set(autoCloseInterval.rawValue, forKey: Key.autoCloseInterval) } }
    @Published var closeAfterDragging: Bool { didSet { defaults.set(closeAfterDragging, forKey: Key.closeAfterDragging) } }
    @Published var closeAfterUploading: Bool { didSet { defaults.set(closeAfterUploading, forKey: Key.closeAfterUploading) } }
    @Published var saveButtonBehavior: SaveButtonBehavior { didSet { defaults.set(saveButtonBehavior.rawValue, forKey: Key.saveButtonBehavior) } }

    // MARK: Screenshots and Advanced
    @Published var fileFormat: ExportFormat { didSet { defaults.set(fileFormat.rawValue, forKey: Key.fileFormat) } }
    @Published var scaleRetinaTo1x: Bool { didSet { defaults.set(scaleRetinaTo1x, forKey: Key.scaleRetinaTo1x) } }
    @Published var convertToSRGB: Bool { didSet { defaults.set(convertToSRGB, forKey: Key.convertToSRGB) } }
    @Published var addBorder: Bool { didSet { defaults.set(addBorder, forKey: Key.addBorder) } }
    @Published var crosshairMode: CrosshairMode { didSet { defaults.set(crosshairMode.rawValue, forKey: Key.crosshairMode) } }
    @Published var freezeScreen: Bool { didSet { defaults.set(freezeScreen, forKey: Key.freezeScreen) } }
    /// Shown only while crosshair mode is on.
    @Published var showMagnifier: Bool { didSet { defaults.set(showMagnifier, forKey: Key.showMagnifier) } }
    @Published var selfTimerInterval: SelfTimerInterval { didSet { defaults.set(selfTimerInterval.rawValue, forKey: Key.selfTimerInterval) } }
    @Published var retinaSuffix: Bool { didSet { defaults.set(retinaSuffix, forKey: Key.retinaSuffix) } }
    /// See `NameTemplate`.
    @Published var nameTemplate: String { didSet { defaults.set(nameTemplate, forKey: Key.nameTemplate) } }
    /// The date and time in a name are of UTC, not of this Mac's time zone.
    @Published var usesUTCInNames: Bool { didSet { defaults.set(usesUTCInNames, forKey: Key.usesUTCInNames) } }
    /// A name leaves out what other systems refuse in one.
    @Published var removesIllegalCharacters: Bool { didSet { defaults.set(removesIllegalCharacters, forKey: Key.removesIllegalCharacters) } }
    var nameTimeZone: TimeZone { usesUTCInNames ? .gmt : .current }
    /// What the Mac plays and the microphone become one track when both were recorded.
    @Published var recordAudioOnOneTrack: Bool { didSet { defaults.set(recordAudioOnOneTrack, forKey: Key.recordAudioOnOneTrack) } }
    /// What `{counter}` gives next.
    @Published var nameCounter: Int { didSet { defaults.set(nameCounter, forKey: Key.nameCounter) } }
    @Published var askForNameAfterCapture: Bool { didSet { defaults.set(askForNameAfterCapture, forKey: Key.askForNameAfterCapture) } }
    @Published var clipboardMode: ClipboardMode { didSet { defaults.set(clipboardMode.rawValue, forKey: Key.clipboardMode) } }
    /// All-In-One: Remember last selection. Off, it opens on the middle of
    /// the screen each time.
    @Published var rememberAllInOneSelection: Bool {
        didSet { defaults.set(rememberAllInOneSelection, forKey: Key.rememberAllInOneSelection) }
    }
    @Published var pinRoundedCorners: Bool { didSet { defaults.set(pinRoundedCorners, forKey: Key.pinRoundedCorners) } }
    @Published var pinShadow: Bool { didSet { defaults.set(pinShadow, forKey: Key.pinShadow) } }
    @Published var pinBorder: Bool { didSet { defaults.set(pinBorder, forKey: Key.pinBorder) } }

    /// How long Capture History keeps captures.
    @Published var historyRetention: HistoryRetention { didSet { defaults.set(historyRetention.rawValue, forKey: Key.historyRetention) } }

    // MARK: Recording
    /// Stop, Pause and the others in a panel beside what is being recorded.
    @Published var showRecordingControls: Bool { didSet { defaults.set(showRecordingControls, forKey: Key.showRecordingControls) } }
    @Published var showRecordingTimeInMenuBar: Bool {
        didSet { defaults.set(showRecordingTimeInMenuBar, forKey: Key.showRecordingTimeInMenuBar) }
    }
    /// Off, choosing what to record starts from the middle of the screen
    /// each time.
    @Published var rememberRecordingSelection: Bool {
        didSet { defaults.set(rememberRecordingSelection, forKey: Key.rememberRecordingSelection) }
    }
    @Published var dimScreenWhileRecording: Bool { didSet { defaults.set(dimScreenWhileRecording, forKey: Key.dimScreenWhileRecording) } }
    @Published var showRecordingCountdown: Bool { didSet { defaults.set(showRecordingCountdown, forKey: Key.showRecordingCountdown) } }
    @Published var recordComputerAudio: Bool { didSet { defaults.set(recordComputerAudio, forKey: Key.recordComputerAudio) } }
    /// A scrolling capture scrolls by itself.
    @Published var scrollingAutoScroll: Bool { didSet { defaults.set(scrollingAutoScroll, forKey: Key.scrollingAutoScroll) } }
    @Published var recordMicrophone: Bool { didSet { defaults.set(recordMicrophone, forKey: Key.recordMicrophone) } }
    /// nil is the microphone chosen in System Settings.
    @Published var microphoneDeviceID: String? { didSet { defaults.set(microphoneDeviceID, forKey: Key.microphoneDeviceID) } }
    @Published var recordAudioInMono: Bool { didSet { defaults.set(recordAudioInMono, forKey: Key.recordAudioInMono) } }
    @Published var showCursorInRecordings: Bool { didSet { defaults.set(showCursorInRecordings, forKey: Key.showCursorInRecordings) } }
    /// A ring round each click.
    @Published var highlightClicks: Bool { didSet { defaults.set(highlightClicks, forKey: Key.highlightClicks) } }
    @Published var clickStyle: ClickStyle {
        didSet {
            defaults.set(clickStyle.color.rawValue, forKey: Key.clickColor)
            defaults.set(Double(clickStyle.size), forKey: Key.clickSize)
            defaults.set(clickStyle.isFilled, forKey: Key.clickFilled)
            defaults.set(clickStyle.isAnimated, forKey: Key.clickAnimated)
        }
    }
    @Published var showKeystrokes: Bool { didSet { defaults.set(showKeystrokes, forKey: Key.showKeystrokes) } }
    @Published var keystrokeStyle: KeystrokeStyle {
        didSet {
            defaults.set(keystrokeStyle.onlyShortcuts, forKey: Key.keystrokesOnlyShortcuts)
            defaults.set(keystrokeStyle.position.rawValue, forKey: Key.keystrokePosition)
            defaults.set(keystrokeStyle.size.rawValue, forKey: Key.keystrokeSize)
            defaults.set(keystrokeStyle.theme.rawValue, forKey: Key.keystrokeTheme)
            defaults.set(keystrokeStyle.blursBackground, forKey: Key.keystrokeBlur)
        }
    }
    @Published var showCamera: Bool { didSet { defaults.set(showCamera, forKey: Key.showCamera) } }
    /// nil is the camera the system prefers.
    @Published var cameraDeviceID: String? { didSet { defaults.set(cameraDeviceID, forKey: Key.cameraDeviceID) } }
    @Published var cameraSize: CameraSize { didSet { defaults.set(cameraSize.rawValue, forKey: Key.cameraSize) } }
    @Published var cameraShape: CameraShape { didSet { defaults.set(cameraShape.rawValue, forKey: Key.cameraShape) } }
    @Published var editPointerLater: Bool { didSet { defaults.set(editPointerLater, forKey: Key.editPointerLater) } }
    /// Whether links and scripts may drive the app. Off until it is wanted.
    @Published var urlAPIEnabled: Bool { didSet { defaults.set(urlAPIEnabled, forKey: Key.urlAPIEnabled) } }
    /// Banners that arrive meanwhile are left out of the picture.
    @Published var hideNotificationsInRecordings: Bool {
        didSet { defaults.set(hideNotificationsInRecordings, forKey: Key.hideNotificationsInRecordings) }
    }
    @Published var maxVideoResolution: VideoResolution { didSet { defaults.set(maxVideoResolution.rawValue, forKey: Key.maxVideoResolution) } }
    @Published var videoFPS: VideoFPS { didSet { defaults.set(videoFPS.rawValue, forKey: Key.videoFPS) } }
    /// Not for a GIF, which has a size of its own.
    @Published var scaleRetinaVideosTo1x: Bool { didSet { defaults.set(scaleRetinaVideosTo1x, forKey: Key.scaleRetinaVideosTo1x) } }
    @Published var gifFPS: Int {
        didSet {
            let allowed = min(max(gifFPS, Self.gifFPSRange.lowerBound), Self.gifFPSRange.upperBound)
            if allowed != gifFPS { gifFPS = allowed }
            defaults.set(allowed, forKey: Key.gifFPS)
        }
    }
    static let gifFPSRange = 5...60
    /// 0 is the smallest file, 1 the best picture.
    @Published var gifQuality: Double { didSet { defaults.set(gifQuality, forKey: Key.gifQuality) } }
    @Published var optimizeGIFs: Bool { didSet { defaults.set(optimizeGIFs, forKey: Key.optimizeGIFs) } }
    @Published var gifSize: GIFSize { didSet { defaults.set(gifSize.rawValue, forKey: Key.gifSize) } }
    var gifOptions: GIFOptions { GIFOptions(fps: gifFPS, quality: gifQuality, optimizes: optimizeGIFs, maxWidth: gifSize.maxWidth) }

    // MARK: Text recognition
    /// A language identifier the recogniser reads; nil detects it.
    @Published var ocrLanguage: String? { didSet { defaults.set(ocrLanguage, forKey: Key.ocrLanguage) } }
    @Published var ocrKeepLineBreaks: Bool { didSet { defaults.set(ocrKeepLineBreaks, forKey: Key.ocrKeepLineBreaks) } }
    @Published var ocrDetectLinks: Bool { didSet { defaults.set(ocrDetectLinks, forKey: Key.ocrDetectLinks) } }

    // MARK: Annotate
    @Published var inverseArrowDirection: Bool { didSet { defaults.set(inverseArrowDirection, forKey: Key.inverseArrowDirection) } }
    @Published var smoothDrawing: Bool { didSet { defaults.set(smoothDrawing, forKey: Key.smoothDrawing) } }
    @Published var shadowOnObjects: Bool { didSet { defaults.set(shadowOnObjects, forKey: Key.shadowOnObjects) } }
    /// Canvas: Automatically expand. An annotation drawn or moved past the
    /// canvas grows it.
    @Published var canvasAutoExpand: Bool { didSet { defaults.set(canvasAutoExpand, forKey: Key.canvasAutoExpand) } }
    /// Background tool: Remember if tool was opened. A new editor opens
    /// with the Background panel as the last one left it.
    @Published var backgroundRememberOpen: Bool {
        didSet { defaults.set(backgroundRememberOpen, forKey: Key.backgroundRememberOpen) }
    }
    /// Whether the Background panel was open when an editor last changed it.
    @Published var backgroundPanelWasOpen: Bool {
        didSet { defaults.set(backgroundPanelWasOpen, forKey: Key.backgroundPanelWasOpen) }
    }
    /// The Background panel's presets, as JSON; checked when read
    /// (`BackgroundStore`).
    /// The preset every screenshot is placed on; nil for none.
    @Published var screenshotBackgroundPreset: UUID? {
        didSet { defaults.set(screenshotBackgroundPreset?.uuidString, forKey: Key.screenshotBackgroundPreset) }
    }
    @Published var backgroundPresets: Data? { didSet { defaults.set(backgroundPresets, forKey: Key.backgroundPresets) } }
    /// The background applied last, as the core's JSON; checked when read.
    @Published var backgroundLastUsed: String? { didSet { defaults.set(backgroundLastUsed, forKey: Key.backgroundLastUsed) } }
    /// The annotation colours the user keeps, as hex codes.
    @Published var favoriteColors: [String] { didSet { defaults.set(favoriteColors, forKey: Key.favoriteColors) } }
    @Published var showColorNames: Bool { didSet { defaults.set(showColorNames, forKey: Key.showColorNames) } }
    @Published var editorAlwaysOnTop: Bool { didSet { defaults.set(editorAlwaysOnTop, forKey: Key.editorAlwaysOnTop) } }
    @Published var editorShowsDockIcon: Bool { didSet { defaults.set(editorShowsDockIcon, forKey: Key.editorShowsDockIcon) } }
    @Published var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Key.hasCompletedOnboarding) } }
    /// The welcome guide's current step while the first run is in progress
    /// (or just before a relaunch for the permission); nil otherwise.
    @Published var onboardingStep: OnboardingStep? {
        didSet { defaults.set(onboardingStep?.rawValue, forKey: Key.onboardingStep) }
    }
    /// Set just before Relaunch to Continue, so the guide opens once in the
    /// new process even after the first run was finished.
    @Published var onboardingRelaunching: Bool {
        didSet { defaults.set(onboardingRelaunching, forKey: Key.onboardingRelaunching) }
    }
    /// The actions (shortcut names) the welcome guide moved onto ⇧⌘3, ⇧⌘4
    /// and ⇧⌘5, so choosing "alongside" later can give back their defaults.
    /// The user asked the app to take macOS's screenshot keys and at least one
    /// is still held.
    @Published var wantsSystemShortcuts: Bool {
        didSet { defaults.set(wantsSystemShortcuts, forKey: Key.wantsSystemShortcuts) }
    }
    @Published var claimedSystemShortcuts: [String] {
        didSet { defaults.set(claimedSystemShortcuts, forKey: Key.claimedSystemShortcuts) }
    }
    /// ⌥⇧5 went from Capture Window to All-In-One (`AllInOneShortcut`).
    @Published var movedWindowShortcut: Bool { didSet { defaults.set(movedWindowShortcut, forKey: Key.movedWindowShortcut) } }
    /// Where the user last left an editor window (moved or resized it); new
    /// editors open there while it still fits a screen.
    @Published var editorWindowFrame: NSRect? {
        didSet { defaults.set(editorWindowFrame.map(NSStringFromRect), forKey: Key.editorWindowFrame) }
    }
    /// The colour, width, font size, arrow style and counter style last
    /// used in an editor; new editors start from them. Stored as JSON and
    /// checked field by field when read.
    @Published var editorStyleDefaults: EditorStyleDefaults? {
        didSet { defaults.set(editorStyleDefaults?.json, forKey: Key.editorStyleDefaults) }
    }
    /// The last area captured on each display, the newest last: read and
    /// written through `LastSelectionStore`.
    @Published var lastSelections: [PreviousArea] {
        didSet { defaults.set(try? JSONEncoder().encode(lastSelections), forKey: Key.lastSelections) }
    }
    /// The same for recordings, which have areas of their own.
    @Published var lastRecordingSelections: [PreviousArea] {
        didSet { defaults.set(try? JSONEncoder().encode(lastRecordingSelections), forKey: Key.lastRecordingSelections) }
    }
    /// The newest of them. Setting it replaces its display's own.
    var previousArea: PreviousArea? {
        get { lastSelections.last }
        set {
            guard let newValue else { return lastSelections = [] }
            lastSelections = lastSelections.filter { $0.displayUUID != newValue.displayUUID } + [newValue]
        }
    }

    /// `bundle` supplies the defaults a build may set in its Info.plist.
    init(defaults: UserDefaults = .standard, bundle: Bundle = .main) {
        self.defaults = defaults
        showOverlayAfterCapture = defaults.bool(forKey: Key.showOverlayAfterCapture, default: true)
        copyAfterCapture = defaults.bool(forKey: Key.copyAfterCapture, default: false)
        saveAfterCapture = defaults.bool(forKey: Key.saveAfterCapture, default: false)
        showOverlayAfterRecording = defaults.bool(forKey: Key.showOverlayAfterRecording, default: true)
        copyAfterRecording = defaults.bool(forKey: Key.copyAfterRecording, default: false)
        saveAfterRecording = defaults.bool(forKey: Key.saveAfterRecording, default: false)
        openVideoEditorAfterRecording = defaults.bool(forKey: Key.openVideoEditorAfterRecording, default: false)
        if let path = defaults.string(forKey: Key.saveFolder), !path.isEmpty {
            saveFolder = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            saveFolder = Self.defaultSaveFolder
        }
        overlaySide = defaults.string(forKey: Key.overlaySide).flatMap(OverlaySide.init(rawValue:)) ?? .left
        windowShadow = defaults.bool(forKey: Key.windowShadow, default: true)
        showCursorInFullscreen = defaults.bool(forKey: Key.showCursorInFullscreen, default: false)
        playSounds = defaults.bool(forKey: Key.playSounds, default: false)
        shutterSound = defaults.value(forKey: Key.shutterSound, default: ShutterSound.standard)
        showMenuBarIcon = defaults.bool(forKey: Key.showMenuBarIcon, default: true)
        annotateAfterCapture = defaults.bool(forKey: Key.annotateAfterCapture, default: false)
        pinAfterCapture = defaults.bool(forKey: Key.pinAfterCapture, default: false)
        uploadAfterCapture = defaults.bool(forKey: Key.uploadAfterCapture, default: false)
        uploadQuality = defaults.value(forKey: Key.uploadQuality, default: UploadQuality.original)
        copyLinkWhenUploadStarts = defaults.bool(forKey: Key.copyLinkWhenUploadStarts, default: false)
        showRecentUploads = defaults.bool(forKey: Key.showRecentUploads, default: true)
        driveFolder = DriveFolder.cleaned(defaults.string(forKey: Key.driveFolder) ?? "") ?? DriveFolder.usual
        ownDriveFolders = defaults.stringArray(forKey: Key.ownDriveFolders) ?? []
        recentUploads = defaults.data(forKey: Key.recentUploads).flatMap { try? JSONDecoder().decode([RecentUpload].self, from: $0) } ?? []
        ignoreAfterCaptureInActionShortcuts = defaults.bool(forKey: Key.ignoreAfterCaptureInActionShortcuts, default: true)
        enteredGoogleClientID = defaults.string(forKey: Key.googleClientID) ?? ""
        bundledGoogleClientID = (bundle.object(forInfoDictionaryKey: Self.bundledGoogleClientIDKey) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        sharePublicly = defaults.bool(forKey: Key.sharePublicly, default: true)
        uploadAfterRecording = defaults.bool(forKey: Key.uploadAfterRecording, default: false)
        hideDesktopIconsWhileCapturing = defaults.bool(forKey: Key.hideDesktopIconsWhileCapturing, default: false)
        desktopCover = defaults.value(forKey: Key.desktopCover, default: DesktopCover.wallpaper)
        desktopCoverImage = defaults.string(forKey: Key.desktopCoverImage).map { URL(fileURLWithPath: $0) }
        desktopCoverColor = defaults.string(forKey: Key.desktopCoverColor).flatMap { HexColor.color($0) == nil ? nil : $0 } ?? "#1E1E1E"
        keepCoverAcrossSpaces = defaults.bool(forKey: Key.keepCoverAcrossSpaces, default: false)
        windowBackground = defaults.value(forKey: Key.windowBackground, default: WindowBackground.wallpaper)
        windowPadding = defaults.double(forKey: Key.windowPadding, default: 0.5, in: 0...1)
        moveOverlayToActiveScreen = defaults.bool(forKey: Key.moveOverlayToActiveScreen, default: true)
        overlaySize = defaults.int(forKey: Key.overlaySize, default: 2, in: 0...4)
        autoCloseEnabled = defaults.bool(forKey: Key.autoCloseEnabled, default: false)
        autoCloseAction = defaults.value(forKey: Key.autoCloseAction, default: AutoCloseAction.saveAndClose)
        autoCloseInterval = defaults.value(forKey: Key.autoCloseInterval, default: AutoCloseInterval.s30)
        closeAfterDragging = defaults.bool(forKey: Key.closeAfterDragging, default: true)
        closeAfterUploading = defaults.bool(forKey: Key.closeAfterUploading, default: true)
        saveButtonBehavior = defaults.value(forKey: Key.saveButtonBehavior, default: SaveButtonBehavior.exportLocation)
        fileFormat = defaults.value(forKey: Key.fileFormat, default: ExportFormat.png)
        scaleRetinaTo1x = defaults.bool(forKey: Key.scaleRetinaTo1x, default: false)
        convertToSRGB = defaults.bool(forKey: Key.convertToSRGB, default: false)
        addBorder = defaults.bool(forKey: Key.addBorder, default: false)
        crosshairMode = defaults.value(forKey: Key.crosshairMode, default: CrosshairMode.disabled)
        freezeScreen = defaults.bool(forKey: Key.freezeScreen, default: false)
        showMagnifier = defaults.bool(forKey: Key.showMagnifier, default: false)
        selfTimerInterval = defaults.value(forKey: Key.selfTimerInterval, default: SelfTimerInterval.s5)
        retinaSuffix = defaults.bool(forKey: Key.retinaSuffix, default: true)
        nameTemplate = defaults.string(forKey: Key.nameTemplate) ?? NameTemplate.standard.pattern
        usesUTCInNames = defaults.bool(forKey: Key.usesUTCInNames)
        removesIllegalCharacters = defaults.bool(forKey: Key.removesIllegalCharacters, default: true)
        recordAudioOnOneTrack = defaults.bool(forKey: Key.recordAudioOnOneTrack)
        nameCounter = defaults.int(forKey: Key.nameCounter, default: 1, in: 0...Int.max)
        askForNameAfterCapture = defaults.bool(forKey: Key.askForNameAfterCapture, default: false)
        clipboardMode = defaults.value(forKey: Key.clipboardMode, default: ClipboardMode.fileAndImage)
        rememberAllInOneSelection = defaults.bool(forKey: Key.rememberAllInOneSelection, default: true)
        movedWindowShortcut = defaults.bool(forKey: Key.movedWindowShortcut, default: false)
        pinRoundedCorners = defaults.bool(forKey: Key.pinRoundedCorners, default: true)
        pinShadow = defaults.bool(forKey: Key.pinShadow, default: true)
        pinBorder = defaults.bool(forKey: Key.pinBorder, default: true)
        historyRetention = defaults.value(forKey: Key.historyRetention, default: HistoryRetention.week1)
        showRecordingControls = defaults.bool(forKey: Key.showRecordingControls, default: true)
        showRecordingTimeInMenuBar = defaults.bool(forKey: Key.showRecordingTimeInMenuBar, default: false)
        rememberRecordingSelection = defaults.bool(forKey: Key.rememberRecordingSelection, default: false)
        dimScreenWhileRecording = defaults.bool(forKey: Key.dimScreenWhileRecording, default: true)
        showRecordingCountdown = defaults.bool(forKey: Key.showRecordingCountdown, default: false)
        recordComputerAudio = defaults.bool(forKey: Key.recordComputerAudio, default: false)
        scrollingAutoScroll = defaults.bool(forKey: Key.scrollingAutoScroll, default: false)
        recordMicrophone = defaults.bool(forKey: Key.recordMicrophone, default: false)
        microphoneDeviceID = defaults.string(forKey: Key.microphoneDeviceID)
        recordAudioInMono = defaults.bool(forKey: Key.recordAudioInMono, default: false)
        showCursorInRecordings = defaults.bool(forKey: Key.showCursorInRecordings, default: true)
        highlightClicks = defaults.bool(forKey: Key.highlightClicks, default: false)
        let ring = ClickStyle()
        clickStyle = ClickStyle(color: defaults.value(forKey: Key.clickColor, default: ring.color),
                                size: defaults.double(forKey: Key.clickSize, default: ring.size, in: ClickStyle.sizes),
                                isFilled: defaults.bool(forKey: Key.clickFilled, default: ring.isFilled),
                                isAnimated: defaults.bool(forKey: Key.clickAnimated, default: ring.isAnimated))
        showKeystrokes = defaults.bool(forKey: Key.showKeystrokes, default: false)
        keystrokeStyle = KeystrokeStyle(onlyShortcuts: defaults.bool(forKey: Key.keystrokesOnlyShortcuts, default: true),
                                        position: defaults.value(forKey: Key.keystrokePosition, default: KeystrokePosition.bottomCenter),
                                        size: defaults.value(forKey: Key.keystrokeSize, default: KeystrokeSize.medium),
                                        theme: defaults.value(forKey: Key.keystrokeTheme, default: KeystrokeTheme.dark),
                                        blursBackground: defaults.bool(forKey: Key.keystrokeBlur, default: true))
        showCamera = defaults.bool(forKey: Key.showCamera, default: false)
        cameraDeviceID = defaults.string(forKey: Key.cameraDeviceID)
        cameraSize = defaults.value(forKey: Key.cameraSize, default: CameraSize.medium)
        cameraShape = defaults.value(forKey: Key.cameraShape, default: CameraShape.circle)
        editPointerLater = defaults.bool(forKey: Key.editPointerLater)
        urlAPIEnabled = defaults.bool(forKey: Key.urlAPIEnabled, default: false)
        hideNotificationsInRecordings = defaults.bool(forKey: Key.hideNotificationsInRecordings, default: false)
        let gif = GIFOptions()
        maxVideoResolution = defaults.value(forKey: Key.maxVideoResolution, default: VideoResolution.original)
        videoFPS = defaults.value(forKey: Key.videoFPS, default: VideoFPS.f60)
        scaleRetinaVideosTo1x = defaults.bool(forKey: Key.scaleRetinaVideosTo1x, default: false)
        gifFPS = defaults.int(forKey: Key.gifFPS, default: gif.fps, in: Self.gifFPSRange)
        gifQuality = defaults.double(forKey: Key.gifQuality, default: gif.quality, in: 0...1)
        optimizeGIFs = defaults.bool(forKey: Key.optimizeGIFs, default: gif.optimizes)
        gifSize = defaults.value(forKey: Key.gifSize, default: GIFSize.w800)
        ocrLanguage = defaults.string(forKey: Key.ocrLanguage)
        ocrKeepLineBreaks = defaults.bool(forKey: Key.ocrKeepLineBreaks, default: false)
        ocrDetectLinks = defaults.bool(forKey: Key.ocrDetectLinks, default: true)
        inverseArrowDirection = defaults.bool(forKey: Key.inverseArrowDirection, default: false)
        smoothDrawing = defaults.bool(forKey: Key.smoothDrawing, default: true)
        shadowOnObjects = defaults.bool(forKey: Key.shadowOnObjects, default: true)
        canvasAutoExpand = defaults.bool(forKey: Key.canvasAutoExpand, default: false)
        backgroundRememberOpen = defaults.bool(forKey: Key.backgroundRememberOpen, default: false)
        backgroundPanelWasOpen = defaults.bool(forKey: Key.backgroundPanelWasOpen, default: false)
        screenshotBackgroundPreset = defaults.string(forKey: Key.screenshotBackgroundPreset).flatMap(UUID.init(uuidString:))
        backgroundPresets = defaults.data(forKey: Key.backgroundPresets)
        backgroundLastUsed = defaults.string(forKey: Key.backgroundLastUsed)
        favoriteColors = defaults.stringArray(forKey: Key.favoriteColors) ?? []
        showColorNames = defaults.bool(forKey: Key.showColorNames, default: false)
        editorAlwaysOnTop = defaults.bool(forKey: Key.editorAlwaysOnTop, default: false)
        editorShowsDockIcon = defaults.bool(forKey: Key.editorShowsDockIcon, default: true)
        hasCompletedOnboarding = defaults.bool(forKey: Key.hasCompletedOnboarding, default: false)
        onboardingStep = defaults.string(forKey: Key.onboardingStep).flatMap(OnboardingStep.init(rawValue:))
        onboardingRelaunching = defaults.bool(forKey: Key.onboardingRelaunching, default: false)
        wantsSystemShortcuts = defaults.bool(forKey: Key.wantsSystemShortcuts, default: false)
        claimedSystemShortcuts = defaults.stringArray(forKey: Key.claimedSystemShortcuts) ?? []
        lastSelections = defaults.data(forKey: Key.lastSelections).flatMap { try? JSONDecoder().decode([PreviousArea].self, from: $0) } ?? []
        lastRecordingSelections = defaults.data(forKey: Key.lastRecordingSelections)
            .flatMap { try? JSONDecoder().decode([PreviousArea].self, from: $0) } ?? []
        editorWindowFrame = defaults.string(forKey: Key.editorWindowFrame).map(NSRectFromString).flatMap { $0.isEmpty ? nil : $0 }
        editorStyleDefaults = defaults.data(forKey: Key.editorStyleDefaults).flatMap(EditorStyleDefaults.decode)
        migrateIfNeeded()
    }

    /// One-time moves of settings stored by earlier versions.
    private func migrateIfNeeded() {
        // The quick-access auto-close popup ("Never", "After 30 seconds", …)
        // became an Enable checkbox, an interval and an action. Its users had
        // only ever seen thumbnails close, so they keep Close.
        if let old = defaults.string(forKey: Key.legacyOverlayAutoClose) {
            if let interval = AutoCloseInterval(rawValue: old) {
                autoCloseEnabled = true
                autoCloseInterval = interval
            } else {
                autoCloseEnabled = false
            }
            autoCloseAction = .close
            defaults.removeObject(forKey: Key.legacyOverlayAutoClose)
        }
        // One previous area became one per display.
        if let old = defaults.data(forKey: Key.legacyPreviousArea) {
            if lastSelections.isEmpty, let area = try? JSONDecoder().decode(PreviousArea.self, from: old) {
                previousArea = area
            }
            defaults.removeObject(forKey: Key.legacyPreviousArea)
        }
    }

    /// Seconds until a thumbnail closes itself; nil when auto-close is off.
    var autoCloseSeconds: TimeInterval? {
        autoCloseEnabled ? autoCloseInterval.seconds : nil
    }

    /// The space around a window capture on its wallpaper: 24 points at the
    /// minimum, 64 at the default (the middle), 128 at the maximum, linear on
    /// each half of the slider.
    var windowPaddingPoints: CGFloat {
        let t = min(max(windowPadding, 0), 1)
        return t <= 0.5 ? CGFloat(24 + (64 - 24) * (t / 0.5)) : CGFloat(64 + (128 - 64) * ((t - 0.5) / 0.5))
    }

    /// The padding on a slider of seven stops with the default on the third.
    var windowPaddingStop: Double {
        get { windowPadding <= 0.5 ? windowPadding * 4 : 2 + (windowPadding - 0.5) * 8 }
        set { windowPadding = newValue <= 2 ? newValue / 4 : 0.5 + (newValue - 2) / 8 }
    }

    /// The five overlay sizes as factors of the standard card size.
    static let overlayScales: [CGFloat] = [0.7, 0.85, 1.0, 1.2, 1.4]

    /// The quick-access card size factor for `overlaySize`.
    var overlayScale: CGFloat {
        Self.overlayScales[min(max(overlaySize, 0), Self.overlayScales.count - 1)]
    }

    /// The Info.plist key of the Google client ID a build supplies.
    /// See `useDriveFolder`.
    func setDriveFolder(_ name: String, own: [String]? = nil) {
        if let own { ownDriveFolders = own }
        driveFolder = name
    }

    static let bundledGoogleClientIDKey = "NBSGoogleClientID"

    static var defaultSaveFolder: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private enum Key {
        static let showOverlayAfterCapture = "showOverlayAfterCapture"
        static let copyAfterCapture = "copyAfterCapture"
        static let saveAfterCapture = "saveAfterCapture"
        static let showOverlayAfterRecording = "showOverlayAfterRecording"
        static let copyAfterRecording = "copyAfterRecording"
        static let saveAfterRecording = "saveAfterRecording"
        static let openVideoEditorAfterRecording = "openVideoEditorAfterRecording"
        static let saveFolder = "saveFolder"
        static let overlaySide = "overlaySide"
        /// Replaced by autoCloseEnabled, autoCloseAction and autoCloseInterval.
        static let legacyOverlayAutoClose = "overlayAutoClose"
        static let windowShadow = "windowShadow"
        static let showCursorInFullscreen = "showCursorInFullscreen"
        /// Replaced by lastSelections.
        static let legacyPreviousArea = "previousArea"
        static let lastSelections = "lastSelections"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let onboardingStep = "onboardingStep"
        static let wantsSystemShortcuts = "wantsSystemShortcuts"
        static let claimedSystemShortcuts = "claimedSystemShortcuts"
        static let onboardingRelaunching = "onboardingRelaunching"
        static let playSounds = "playSounds"
        static let shutterSound = "shutterSound"
        static let showMenuBarIcon = "showMenuBarIcon"
        static let annotateAfterCapture = "annotateAfterCapture"
        static let pinAfterCapture = "pinAfterCapture"
        static let uploadAfterCapture = "uploadAfterCapture"
        static let uploadQuality = "uploadQuality"
        static let copyLinkWhenUploadStarts = "copyLinkWhenUploadStarts"
        static let showRecentUploads = "showRecentUploads"
        static let driveFolder = "driveFolder"
        static let ownDriveFolders = "ownDriveFolders"
        static let recentUploads = "recentUploads"
        static let ignoreAfterCaptureInActionShortcuts = "ignoreAfterCaptureInActionShortcuts"
        static let googleClientID = "googleClientID"
        static let sharePublicly = "sharePublicly"
        static let uploadAfterRecording = "uploadAfterRecording"
        static let hideDesktopIconsWhileCapturing = "hideDesktopIconsWhileCapturing"
        static let desktopCover = "desktopCover"
        static let desktopCoverImage = "desktopCoverImage"
        static let desktopCoverColor = "desktopCoverColor"
        static let keepCoverAcrossSpaces = "keepCoverAcrossSpaces"
        static let windowBackground = "windowBackground"
        static let windowPadding = "windowPadding"
        static let moveOverlayToActiveScreen = "moveOverlayToActiveScreen"
        static let overlaySize = "overlaySize"
        static let autoCloseEnabled = "autoCloseEnabled"
        static let autoCloseAction = "autoCloseAction"
        static let autoCloseInterval = "autoCloseInterval"
        static let closeAfterDragging = "closeAfterDragging"
        static let closeAfterUploading = "closeAfterUploading"
        static let saveButtonBehavior = "saveButtonBehavior"
        static let fileFormat = "fileFormat"
        static let scaleRetinaTo1x = "scaleRetinaTo1x"
        static let convertToSRGB = "convertToSRGB"
        static let addBorder = "addBorder"
        static let crosshairMode = "crosshairMode"
        static let freezeScreen = "freezeScreen"
        static let showMagnifier = "showMagnifier"
        static let selfTimerInterval = "selfTimerInterval"
        static let retinaSuffix = "retinaSuffix"
        static let nameTemplate = "nameTemplate"
        static let usesUTCInNames = "usesUTCInNames"
        static let removesIllegalCharacters = "removesIllegalCharacters"
        static let recordAudioOnOneTrack = "recordAudioOnOneTrack"
        static let nameCounter = "nameCounter"
        static let askForNameAfterCapture = "askForNameAfterCapture"
        static let clipboardMode = "clipboardMode"
        static let rememberAllInOneSelection = "rememberAllInOneSelection"
        static let movedWindowShortcut = "movedWindowShortcut"
        static let pinRoundedCorners = "pinRoundedCorners"
        static let pinShadow = "pinShadow"
        static let pinBorder = "pinBorder"
        static let historyRetention = "historyRetention"
        static let showRecordingControls = "showRecordingControls"
        static let showRecordingTimeInMenuBar = "showRecordingTimeInMenuBar"
        static let rememberRecordingSelection = "rememberRecordingSelection"
        static let dimScreenWhileRecording = "dimScreenWhileRecording"
        static let showRecordingCountdown = "showRecordingCountdown"
        static let recordComputerAudio = "recordComputerAudio"
        static let scrollingAutoScroll = "scrollingAutoScroll"
        static let recordMicrophone = "recordMicrophone"
        static let microphoneDeviceID = "microphoneDeviceID"
        static let recordAudioInMono = "recordAudioInMono"
        static let showCursorInRecordings = "showCursorInRecordings"
        static let highlightClicks = "highlightClicks"
        static let clickColor = "clickColor"
        static let clickSize = "clickSize"
        static let showKeystrokes = "showKeystrokes"
        static let keystrokesOnlyShortcuts = "keystrokesOnlyShortcuts"
        static let keystrokeBlur = "keystrokeBlur"
        static let keystrokePosition = "keystrokePosition"
        static let showCamera = "showCamera"
        static let cameraDeviceID = "cameraDeviceID"
        static let cameraSize = "cameraSize"
        static let cameraShape = "cameraShape"
        static let clickFilled = "clickFilled"
        static let clickAnimated = "clickAnimated"
        static let keystrokeSize = "keystrokeSize"
        static let keystrokeTheme = "keystrokeTheme"
        static let editPointerLater = "editPointerLater"
        static let urlAPIEnabled = "urlAPIEnabled"
        static let hideNotificationsInRecordings = "hideNotificationsInRecordings"
        static let maxVideoResolution = "maxVideoResolution"
        static let videoFPS = "videoFPS"
        static let scaleRetinaVideosTo1x = "scaleRetinaVideosTo1x"
        static let gifFPS = "gifFPS"
        static let gifQuality = "gifQuality"
        static let optimizeGIFs = "optimizeGIFs"
        static let gifSize = "gifSize"
        static let lastRecordingSelections = "lastRecordingSelections"
        static let ocrLanguage = "ocrLanguage"
        static let ocrKeepLineBreaks = "ocrKeepLineBreaks"
        static let ocrDetectLinks = "ocrDetectLinks"
        static let inverseArrowDirection = "inverseArrowDirection"
        static let smoothDrawing = "smoothDrawing"
        static let shadowOnObjects = "shadowOnObjects"
        static let canvasAutoExpand = "canvasAutoExpand"
        static let backgroundRememberOpen = "backgroundRememberOpen"
        static let backgroundPanelWasOpen = "backgroundPanelWasOpen"
        static let screenshotBackgroundPreset = "screenshotBackgroundPreset"
        static let backgroundPresets = "backgroundPresets"
        static let backgroundLastUsed = "backgroundLastUsed"
        static let favoriteColors = "favoriteColors"
        static let showColorNames = "showColorNames"
        static let editorAlwaysOnTop = "editorAlwaysOnTop"
        static let editorShowsDockIcon = "editorShowsDockIcon"
        static let editorWindowFrame = "editorWindowFrame"
        static let editorStyleDefaults = "editorStyleDefaults"
    }
}

private extension UserDefaults {
    func bool(forKey key: String, default value: Bool) -> Bool {
        object(forKey: key) == nil ? value : bool(forKey: key)
    }

    /// A stored number clamped into `range`; the default when none is stored.
    func double(forKey key: String, default value: Double, in range: ClosedRange<Double>) -> Double {
        guard object(forKey: key) != nil else { return value }
        let stored = double(forKey: key)
        return stored.isFinite ? min(max(stored, range.lowerBound), range.upperBound) : value
    }

    func int(forKey key: String, default value: Int, in range: ClosedRange<Int>) -> Int {
        guard object(forKey: key) != nil else { return value }
        return min(max(integer(forKey: key), range.lowerBound), range.upperBound)
    }

    /// A stored enum case; the default for a missing or unknown string.
    func value<T: RawRepresentable>(forKey key: String, default value: T) -> T where T.RawValue == String {
        string(forKey: key).flatMap(T.init(rawValue:)) ?? value
    }
}
