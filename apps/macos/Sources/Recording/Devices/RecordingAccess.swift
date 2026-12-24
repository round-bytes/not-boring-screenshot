import AVFoundation

/// Asks for a kind of device, at most once while the app runs.
@MainActor
final class DeviceAccess {
    private let authorizer: DeviceAuthorizing
    private var hasAsked = false

    init(_ authorizer: DeviceAuthorizing) {
        self.authorizer = authorizer
    }

    var isAllowed: Bool { authorizer.status == .authorized }
    /// Whether turning the device on brings up the system's question.
    var needsToAsk: Bool { !hasAsked && authorizer.status == .notDetermined }

    /// Returns when the user has answered; at once when there is nothing to
    /// ask.
    func ask() async {
        guard needsToAsk else { return }
        hasAsked = true
        _ = await authorizer.request()
    }
}

/// What macOS lets a recording use besides the screen. The app has one of
/// them, so that nothing is asked twice wherever it is turned on.
@MainActor
final class RecordingAccess {
    private let microphone: DeviceAccess, camera: DeviceAccess
    private let keys: SettingsAccess

    init(_ inputs: RecordingInputs) {
        (microphone, camera, keys) = (DeviceAccess(inputs.microphones), DeviceAccess(inputs.cameras), SettingsAccess(inputs.keys))
    }

    /// Whether turning the part on brings up the system's question.
    func needsToAsk(_ permission: RecordingPermission) -> Bool {
        switch permission {
        case .microphone: microphone.needsToAsk
        case .camera: camera.needsToAsk
        case .inputMonitoring: keys.needsToAsk
        }
    }

    /// nil when it is allowed.
    func refusal(of permission: RecordingPermission) -> PermissionRefusal? {
        let isAllowed = switch permission {
        case .microphone: microphone.isAllowed
        case .camera: camera.isAllowed
        case .inputMonitoring: keys.refusal == nil
        }
        return isAllowed ? nil : needsToAsk(permission) ? .notAsked : .refused
    }

    /// Brings up the system's question, unless it had its answer, and returns
    /// what came of it. For a device that is when the user has answered. For
    /// the keyboard the answer is given in System Settings and nobody says
    /// when, so it returns at once, with the question on the screen.
    func ask(_ permission: RecordingPermission) async -> PermissionRefusal? {
        guard needsToAsk(permission) else { return refusal(of: permission) }
        switch permission {
        case .microphone: await microphone.ask()
        case .camera: await camera.ask()
        case .inputMonitoring: return keys.ask()
        }
        return refusal(of: permission)
    }
}
