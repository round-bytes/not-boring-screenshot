import AVFoundation
import CoreMedia

/// The microphones connected to this Mac, through AVFoundation. Making one of
/// these asks for nothing and listens to nothing.
struct SystemMicrophones: MicrophoneProviding {
    var status: AVAuthorizationStatus {
        notInTests()
        return AVCaptureDevice.authorizationStatus(for: .audio)
    }

    func request() async -> Bool {
        notInTests()
        return await AVCaptureDevice.requestAccess(for: .audio)
    }

    func devices() -> [AudioDevice] {
        notInTests()
        return AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
            .map { AudioDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    func microphone(_ deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) -> MicrophoneListening {
        notInTests()
        return MicrophoneSource(deviceID: deviceID, onAudio: onAudio, onLost: onLost)
    }

    private func notInTests() {
        assert(!AppDelegate.isRunningTests, "tests use microphones that are not there")
    }
}

/// One microphone, from being listened to until it stops.
final class MicrophoneSource: NSObject, MicrophoneListening, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case notAllowed, notConnected, unusable

        var errorDescription: String? {
            switch self {
            case .notAllowed: return "macOS does not allow it."
            case .notConnected: return "None is connected."
            case .unusable: return "It did not start."
            }
        }
    }

    private let deviceID: String?
    private let onAudio: (CMSampleBuffer) -> Void, onLost: () -> Void
    private let session = AVCaptureSession()
    /// Starting and stopping block while the device does.
    private let control = DispatchQueue(label: "com.roundbytes.notboringscreenshot.microphone", qos: .userInitiated)
    private let samples = DispatchQueue(label: "com.roundbytes.notboringscreenshot.microphone.samples", qos: .userInteractive)
    // Only on `control`.
    private var observers: [NSObjectProtocol] = []

    init(deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) {
        (self.deviceID, self.onAudio, self.onLost) = (deviceID, onAudio, onLost)
    }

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
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw Failure.notAllowed }
        guard let device = deviceID.flatMap({ AVCaptureDevice(uniqueID: $0) }) ?? AVCaptureDevice.default(for: .audio) else {
            throw Failure.notConnected
        }
        let input = try AVCaptureDeviceInput(device: device), output = AVCaptureAudioDataOutput()
        // As the movie takes it, whatever the device's own rate is.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SoundTrack.rate, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: samples)
        guard session.canAddInput(input), session.canAddOutput(output) else { throw Failure.unusable }
        session.addInput(input)
        session.addOutput(output)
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

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let clock = session.synchronizationClock, let sample = Self.onHostClock(sampleBuffer, from: clock) else { return }
        onAudio(sample)
    }

    /// `sample` with its time on the clock the screen's pictures carry. A
    /// device may keep its own, which starts elsewhere and runs a little
    /// faster or slower.
    static func onHostClock(_ sample: CMSampleBuffer, from clock: any CMSyncProtocol) -> CMSampleBuffer? {
        let host = CMClockGetHostTimeClock()
        guard let timing = try? sample.sampleTimingInfos() else { return nil }
        return try? CMSampleBuffer(copying: sample, withNewTiming: timing.map { timing in
            CMSampleTimingInfo(duration: timing.duration, presentationTimeStamp: clock.convertTime(timing.presentationTimeStamp, to: host),
                               decodeTimeStamp: .invalid)
        })
    }
}
