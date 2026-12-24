import Foundation

/// What a part of a recording needs macOS to allow, besides the screen.
enum RecordingPermission {
    case microphone, camera, inputMonitoring

    /// The part's own switch.
    var toggle: String {
        switch self {
        case .microphone: "Microphone"
        case .camera: "Camera"
        case .inputMonitoring: "Keystrokes"
        }
    }

    /// What is missing without it, in one sentence.
    var refusal: String {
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
