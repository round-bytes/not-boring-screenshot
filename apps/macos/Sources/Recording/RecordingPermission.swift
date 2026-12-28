import Foundation

/// What a part of a recording needs macOS to allow, besides the screen.
enum RecordingPermission: CaseIterable {
    case microphone, camera, inputMonitoring

    /// The part's own switch.
    var toggle: String {
        switch self {
        case .microphone: String(localized: .settingsRecordingMicrophone)
        case .camera: String(localized: .permissionCamera)
        case .inputMonitoring: String(localized: .permissionKeystrokes)
        }
    }

    /// Whether that part is wanted.
    var setting: ReferenceWritableKeyPath<AppSettings, Bool> {
        switch self {
        case .microphone: \.recordMicrophone
        case .camera: \.showCamera
        case .inputMonitoring: \.showKeystrokes
        }
    }

    /// Why the part stays off, for the user.
    func explanation(_ refusal: PermissionRefusal) -> String {
        refusal == .asking ? String(localized: .permissionAllowThenRetry(pane: settingsName, part: toggle)) : missing
    }

    /// What is missing without it, in one sentence.
    private var missing: String {
        switch self {
        case .microphone: String(localized: .permissionMicrophoneMissing)
        case .camera: String(localized: .permissionCameraMissing)
        case .inputMonitoring: String(localized: .permissionKeysMissing)
        }
    }

    var role: Icon.Role {
        switch self {
        case .microphone: .microphoneOff
        case .camera: .cameraOff
        case .inputMonitoring: .keystrokesOff
        }
    }

    /// Its name in System Settings.
    var settingsName: String {
        switch self {
        case .microphone: String(localized: .settingsRecordingMicrophone)
        case .camera: String(localized: .permissionCamera)
        case .inputMonitoring: String(localized: .permissionInputMonitoring)
        }
    }

    private var settings: URL {
        switch self {
        case .microphone: SystemSettingsLinks.microphone
        case .camera: SystemSettingsLinks.camera
        case .inputMonitoring: SystemSettingsLinks.inputMonitoring
        }
    }

    func openSettings() { SystemSettingsLinks.open(settings, fallback: SystemSettingsLinks.privacy) }
}
