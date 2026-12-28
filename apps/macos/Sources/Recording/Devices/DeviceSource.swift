import AVFoundation

/// A microphone or a camera, from being opened until it is closed.
class DeviceSource: NSObject, @unchecked Sendable {
    enum Failure: LocalizedError {
        case notAllowed, notConnected, unusable

        var errorDescription: String? {
            switch self {
            case .notAllowed: return String(localized: .deviceNotAllowed)
            case .notConnected: return String(localized: .deviceNotConnected)
            case .unusable: return String(localized: .deviceUnusable)
            }
        }
    }

    let session = AVCaptureSession()
    private let media: AVMediaType, deviceID: String?, onLost: () -> Void
    /// Starting and stopping block while the device does.
    private let control: DispatchQueue
    // Only on `control`.
    private var observers: [NSObjectProtocol] = []

    /// `onLost` comes on any thread, when the device was disconnected or
    /// gave up.
    init(_ media: AVMediaType, deviceID: String?, onLost: @escaping () -> Void) {
        (self.media, self.deviceID, self.onLost) = (media, deviceID, onLost)
        control = DispatchQueue(label: "com.roundbytes.notboringscreenshot.device.\(media.rawValue)", qos: .userInitiated)
    }

    /// Used when no device was chosen, or the chosen one is not connected.
    var usualDevice: AVCaptureDevice? { AVCaptureDevice.default(for: media) }

    /// What takes the device's pictures or sound; nil when `session` has it
    /// already.
    func makeOutput() -> AVCaptureOutput? { nil }

    func start() async throws {
        try await withCheckedThrowingContinuation { (started: CheckedContinuation<Void, Error>) in
            control.async { started.resume(with: Result { try self.open() }) }
        }
    }

    func stop() async {
        await withCheckedContinuation { (stopped: CheckedContinuation<Void, Never>) in
            control.async {
                self.close()
                stopped.resume()
            }
        }
    }

    private func open() throws {
        // Opening the device would bring the system's question up, over what
        // is being recorded.
        guard AVCaptureDevice.authorizationStatus(for: media) == .authorized else { throw Failure.notAllowed }
        guard let device = deviceID.flatMap({ AVCaptureDevice(uniqueID: $0) }) ?? usualDevice else { throw Failure.notConnected }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw Failure.unusable }
        session.addInput(input)
        if let output = makeOutput() {
            guard session.canAddOutput(output) else { throw Failure.unusable }
            session.addOutput(output)
        }
        for (name, object) in [(AVCaptureDevice.wasDisconnectedNotification, device as AnyObject), (AVCaptureSession.runtimeErrorNotification, session)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in self?.onLost() })
        }
        session.startRunning()
        guard session.isRunning else {
            close()
            throw Failure.unusable
        }
    }

    private func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if session.isRunning { session.stopRunning() }
    }
}

/// The devices connected to this Mac, through AVFoundation. Making one of
/// these asks for nothing and opens nothing.
struct SystemDevices {
    let media: AVMediaType
    let types: [AVCaptureDevice.DeviceType]

    var status: AVAuthorizationStatus {
        Self.notInTests()
        return AVCaptureDevice.authorizationStatus(for: media)
    }

    func request() async -> Bool {
        Self.notInTests()
        return await AVCaptureDevice.requestAccess(for: media)
    }

    var connected: [InputDevice] {
        Self.notInTests()
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices
            .map { InputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    static func notInTests() {
        assert(!AppDelegate.isRunningTests, "tests use devices that are not there")
    }
}

extension RecordingInputs {
    /// This Mac's own.
    static var system: RecordingInputs {
        RecordingInputs(microphones: SystemMicrophones(), cameras: SystemCameras(), keys: SystemKeys(), clicks: SystemClicks())
    }
}
