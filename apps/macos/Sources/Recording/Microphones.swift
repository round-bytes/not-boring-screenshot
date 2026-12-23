import AVFoundation
import CoreMedia

/// A microphone as the user knows it.
struct AudioDevice: Equatable, Identifiable {
    let id: String
    let name: String
}

/// Whether the app may listen. macOS asks the user once, and remembers.
protocol MicrophoneAuthorizing {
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
protocol MicrophoneProviding: MicrophoneAuthorizing {
    /// Those connected now.
    func devices() -> [AudioDevice]
    /// The one called `deviceID`; the system's own choice for nil, or when
    /// that one is not connected. The callbacks come on a thread of its own:
    /// `onLost` when it was disconnected or gave up.
    func microphone(_ deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) -> MicrophoneListening
}

/// Asks for the microphone, at most once while the app runs.
@MainActor
final class MicrophoneAccess {
    private let authorizer: MicrophoneAuthorizing
    private var hasAsked = false

    init(_ authorizer: MicrophoneAuthorizing) {
        self.authorizer = authorizer
    }

    var isAllowed: Bool { authorizer.status == .authorized }
    /// Whether turning the microphone on brings up the system's question.
    var needsToAsk: Bool { !hasAsked && authorizer.status == .notDetermined }

    /// Returns when the user has answered; at once when there is nothing to
    /// ask.
    func ask() async {
        guard needsToAsk else { return }
        hasAsked = true
        _ = await authorizer.request()
    }
}
