import Foundation

/// Everything the menu bar menu and the global shortcuts can ask the app to do.
@MainActor
protocol AppActions: AnyObject {
    /// The adjustable selection with its panels.
    func allInOne()
    /// An area whose content is stitched into one picture while it is
    /// scrolled.
    func scrollingCapture()
    func captureArea()
    /// Captures the last area again, with no overlay.
    func captureAreaPrevious()
    /// False when there is no previous area or its display is gone.
    var canCapturePreviousArea: Bool { get }
    func captureWindow()
    func captureFullscreen()
    /// An area capture taken after a countdown.
    func captureWithTimer()
    /// The text of an area, to the clipboard. `lineBreaks` nil follows the
    /// setting.
    func captureText(lineBreaks: Bool?)
    /// Asks what to record and starts; stops a recording in progress.
    func recordScreen()
    /// Whether there is a recording to stop.
    var isRecording: Bool { get }
    /// Holds the recording, or goes on with it.
    func togglePauseRecording()
    /// Throws away what was recorded and starts again.
    func restartRecording()
    /// An area capture that runs only `action` afterwards ("Capture Area & …").
    func captureArea(then action: AfterCaptureAction)
    /// Covers the desktop icons, or uncovers them.
    func toggleDesktopIcons()
    var desktopIconsHidden: Bool { get }
    func showCaptureHistory()
    /// What was uploaded last, newest first; none while the menu is not to
    /// list them.
    var recentUploads: [RecentUpload] { get }
    func copyLink(of upload: RecentUpload)
    func openLink(of upload: RecentUpload)
    func clearRecentUploads()
    func openImage()
    /// The image on the clipboard, opened in the editor; a beep when there
    /// is none.
    func annotateFromClipboard()
    /// Whether there is an image on the clipboard to open.
    var canOpenFromClipboard: Bool { get }
    /// The most recent capture of this session, pinned or opened in the
    /// editor; a beep when there is none.
    func pinLastScreenshot()
    func annotateLastScreenshot()
    /// Asks for a PNG or JPEG, copies it into the session folder and pins it.
    func pinImageFromFile()
    func restoreRecentlyClosed()
    func closeAllOverlays()
    /// Hides every thumbnail, or shows them again.
    func toggleOverlays()
    /// The Save button's action on every thumbnail, oldest first.
    func saveAllOverlays()
    func togglePinnedVisibility()
    func closeAllPinned()
    func unlockAllPinned()
    func showSettings()
    /// Settings, on the About tab.
    func showAbout()
    func showPermissions()
    /// The welcome guide from its first step, every step navigable.
    func showWelcomeGuide()
    /// Whether upload controls are shown (see `AppEnvironment.isCloudAvailable`).
    var isCloudAvailable: Bool { get }
    /// Takes the Control copy-only variants of the capture shortcuts away
    /// while `reason` holds; they come back once no reason does.
    func setControlVariantsPaused(_ paused: Bool, for reason: ControlVariantPause)
}

/// Why the Control variants are off for now.
enum ControlVariantPause: Hashable {
    /// Settings is the key window: a shortcut may be being recorded.
    case settingsWindow
    /// The status menu is open.
    case statusMenu
}
