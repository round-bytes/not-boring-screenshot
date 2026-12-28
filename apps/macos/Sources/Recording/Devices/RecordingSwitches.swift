import Foundation

/// What the microphone popup offers.
enum MicrophoneChoice: Hashable {
    case none
    /// The one the system prefers.
    case standard
    case device(String)

    static func options(_ devices: [InputDevice]) -> [(title: String, value: MicrophoneChoice)] {
        [(String(localized: .commonNone), .none), (String(localized: .deviceSystemDefault), .standard)] + devices.map { ($0.name, .device($0.id)) }
    }
}

/// Turns on, from the settings, the parts of a recording that macOS has to
/// allow, and says why one stays off.
@MainActor
final class RecordingSwitches: ObservableObject {
    /// The last one that could not be turned on.
    @Published private(set) var refused: (part: RecordingPermission, refusal: PermissionRefusal)?
    private let settings: AppSettings
    private let access: RecordingAccess

    init(settings: AppSettings, access: RecordingAccess) {
        self.settings = settings
        self.access = access
    }

    /// On only once macOS allows it, which may take an answer from the user.
    func set(_ part: RecordingPermission, _ isOn: Bool) {
        guard isOn else { return finish(part, false, nil) }
        guard access.needsToAsk(part) else { return finish(part, true, access.refusal(of: part)) }
        Task { finish(part, true, await access.ask(part)) }
    }

    private func finish(_ part: RecordingPermission, _ isWanted: Bool, _ refusal: PermissionRefusal?) {
        settings[keyPath: part.setting] = isWanted && refusal == nil
        if let refusal {
            refused = (part, refusal)
        } else if refused?.part == part {
            refused = nil
        }
    }

    // MARK: The microphone popup

    /// The microphone that will be used, of those connected.
    func microphone(among devices: [InputDevice]) -> MicrophoneChoice {
        guard settings.recordMicrophone else { return .none }
        guard let id = settings.microphoneDeviceID, devices.contains(where: { $0.id == id }) else { return .standard }
        return .device(id)
    }

    func use(_ choice: MicrophoneChoice) {
        switch choice {
        case .none: return set(.microphone, false)
        case .standard: settings.microphoneDeviceID = nil
        case .device(let id): settings.microphoneDeviceID = id
        }
        set(.microphone, true)
    }
}
