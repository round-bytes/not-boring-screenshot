import AppKit
import CoreGraphics

/// The Screen Recording permission, behind a protocol so the UI and the
/// capture pipeline can be tested without the real system prompt.
protocol ScreenCapturePermission {
    /// CGPreflightScreenCaptureAccess: never prompts.
    var isGranted: Bool { get }
    /// CGRequestScreenCaptureAccess: shows the system prompt the first time.
    func request()
    /// Opens System Settings at Privacy & Security › Screen Recording.
    func openSystemSettings()
}

/// Something that can bring up the permission window.
@MainActor
protocol PermissionPresenting: AnyObject {
    func showPermissions()
}

enum SystemSettingsLinks {
    /// Privacy & Security › Screen & System Audio Recording.
    static let screenRecording = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")!
    /// Privacy & Security › Microphone.
    static let microphone = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone")!
    /// Privacy & Security › Camera.
    static let camera = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Camera")!
    /// Privacy & Security › Input Monitoring.
    static let inputMonitoring = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent")!
    /// Privacy & Security › Accessibility.
    static let accessibility = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")!
    /// Privacy & Security, the parent pane.
    static let privacy = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension")!
    /// Keyboard, the parent pane.
    static let keyboard = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!
    /// Keyboard › Keyboard Shortcuts…, the sheet. "Shortcuts" is the anchor the
    /// pane declares for it (see its Keyboard.searchTerms). The sheet has no
    /// anchor for an individual category, so the user still picks Screenshots.
    static let keyboardShortcuts = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts")!

    static func open(_ url: URL, fallback: URL? = nil) {
        if !NSWorkspace.shared.open(url), let fallback {
            NSWorkspace.shared.open(fallback)
        }
    }
}

struct SystemScreenCapturePermission: ScreenCapturePermission {
    var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    func request() {
        _ = CGRequestScreenCaptureAccess()
    }

    func openSystemSettings() {
        SystemSettingsLinks.open(SystemSettingsLinks.screenRecording, fallback: SystemSettingsLinks.privacy)
    }
}
