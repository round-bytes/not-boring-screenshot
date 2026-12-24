import AppKit
import AVFoundation
import CoreMedia

/// A microphone or a camera as the user knows it.
struct InputDevice: Equatable, Identifiable {
    let id: String
    let name: String
}

/// Whether the app may use a kind of device. macOS asks the user once, and
/// remembers.
protocol DeviceAuthorizing {
    var status: AVAuthorizationStatus { get }
    /// Shows the system's question, unless it was answered before.
    func request() async -> Bool
}

/// A microphone that listens from `start` to `stop`.
protocol MicrophoneListening: AnyObject {
    func start() async throws
    func stop() async
}

/// The microphones of a Mac.
protocol MicrophoneProviding: DeviceAuthorizing {
    /// Those connected now.
    func devices() -> [InputDevice]
    /// The one called `deviceID`; the system's own choice for nil, or when
    /// that one is not connected. The callbacks come on a thread of its own:
    /// `onLost` when it was disconnected or gave up.
    func microphone(_ deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) -> MicrophoneListening
}

/// A camera that films from `start` to `stop`.
protocol CameraFilming: AnyObject {
    /// Shows what it sees.
    var picture: CALayer { get }
    /// Returns when there is something to see.
    func start() async throws
    func stop() async
}

/// The cameras of a Mac.
protocol CameraProviding: DeviceAuthorizing {
    /// Those connected now.
    func devices() -> [InputDevice]
    /// As for a microphone.
    func camera(_ deviceID: String?, onLost: @escaping () -> Void) -> CameraFilming
}

/// The keys pressed in any app, from `start` to `stop`.
protocol KeyListening: AnyObject {
    /// Whether macOS lets this app see them ("Input Monitoring").
    var isGranted: Bool { get }
    /// The user was never asked.
    var isUndecided: Bool { get }
    /// Brings up the system's question and returns at once, with the
    /// question still on the screen; true when the keys may be seen already.
    func request() -> Bool
    /// False when they cannot be seen.
    func start(_ onKey: @escaping (KeyPress) -> Void) -> Bool
    func stop()
}

/// The clicks (global points) in what a recording may show, from `start` to
/// `stop`.
protocol ClickListening: AnyObject {
    func start(_ onClick: @escaping (CGPoint) -> Void)
    func stop()
}

/// Everything a recording may take besides the screen.
struct RecordingInputs {
    let microphones: MicrophoneProviding
    let cameras: CameraProviding
    let keys: KeyListening
    let clicks: ClickListening
}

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
