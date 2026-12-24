import Foundation

/// What a part of a recording needs macOS to allow, besides the screen.
enum RecordingPermission: CaseIterable {
    case microphone, camera, inputMonitoring

    /// The part's own switch.
    var toggle: String {
        switch self {
        case .microphone: "Microphone"
        case .camera: "Camera"
        case .inputMonitoring: "Keystrokes"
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
    func explanation(_ refusal: RecordingAccess.Refusal) -> String {
        refusal == .asking ? "Allow this app under \(settingsName) in System Settings, then turn \(toggle) on again." : missing
    }

    /// What is missing without it, in one sentence.
    private var missing: String {
        switch self {
        case .microphone: "macOS does not allow this app to use the microphone, so it is not recorded."
        case .camera: "macOS does not allow this app to use the camera, so it is not in the recording."
        case .inputMonitoring: "macOS does not allow this app to see the keys you press, so they are not in the recording."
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
        case .microphone: "Microphone"
        case .camera: "Camera"
        case .inputMonitoring: "Input Monitoring"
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
