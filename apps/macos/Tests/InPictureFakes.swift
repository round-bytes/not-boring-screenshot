import AppKit
import AVFoundation
@testable import NotBoringScreenshot

/// Cameras that are not there: nothing in the tests asks for or films with a
/// real one.
final class FakeCameras: CameraProviding {
    var status = AVAuthorizationStatus.authorized
    /// What the user answers.
    var answer = true
    private(set) var requests = 0
    var connected = [InputDevice(id: "built-in", name: "Built-in Camera"), InputDevice(id: "usb", name: "USB Camera")]
    var startError: Error?
    /// Runs while a camera starts.
    var whileStarting: (@MainActor () async -> Void)?
    private(set) var opened: [FakeCamera] = []

    func request() async -> Bool {
        requests += 1
        status = answer ? .authorized : .denied
        return answer
    }

    func devices() -> [InputDevice] { connected }

    func camera(_ deviceID: String?, onLost: @escaping () -> Void) -> CameraFilming {
        let camera = FakeCamera(deviceID: deviceID, onLost: onLost)
        (camera.startError, camera.whileStarting) = (startError, whileStarting)
        opened.append(camera)
        return camera
    }
}

final class FakeCamera: CameraFilming {
    let deviceID: String?
    let picture = CALayer()
    let onLost: () -> Void
    var startError: Error?
    var whileStarting: (@MainActor () async -> Void)?
    private(set) var isRunning = false

    init(deviceID: String?, onLost: @escaping () -> Void) { (self.deviceID, self.onLost) = (deviceID, onLost) }

    func start() async throws {
        await whileStarting?()
        if let startError { throw startError }
        isRunning = true
    }

    func stop() async { isRunning = false }
}

/// A keyboard nobody types on.
final class FakeKeys: KeyListening {
    var isGranted = true
    var isUndecided = false
    /// What comes of asking, by the time the request returns.
    var answer = false
    var whileAsking: (@MainActor () -> Void)?
    private(set) var requests = 0
    /// Whether the system lets the app listen.
    var starts = true
    private(set) var onKey: ((KeyPress) -> Void)?

    func request() -> Bool {
        requests += 1
        MainActor.assumeIsolated { whileAsking?() }
        isGranted = answer
        return answer
    }

    func start(_ onKey: @escaping (KeyPress) -> Void) -> Bool {
        if starts { self.onKey = onKey }
        return starts
    }

    func stop() { onKey = nil }
}

/// A mouse nobody clicks.
final class FakeClicks: ClickListening {
    private(set) var onClick: ((CGPoint) -> Void)?
    func start(_ onClick: @escaping (CGPoint) -> Void) { self.onClick = onClick }
    func stop() { onClick = nil }
}

extension RecordingInputs {
    static func fake(microphones: FakeMicrophones = FakeMicrophones(), cameras: FakeCameras = FakeCameras(), keys: FakeKeys = FakeKeys(),
                     clicks: FakeClicks = FakeClicks()) -> RecordingInputs {
        RecordingInputs(microphones: microphones, cameras: cameras, keys: keys, clicks: clicks)
    }
}
