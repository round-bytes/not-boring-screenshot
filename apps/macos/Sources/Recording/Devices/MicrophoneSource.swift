import AVFoundation
import CoreMedia

struct SystemMicrophones: MicrophoneProviding {
    private let system = SystemDevices(media: .audio, types: [.microphone, .external])

    var status: AVAuthorizationStatus { system.status }
    func request() async -> Bool { await system.request() }
    func devices() -> [InputDevice] { system.connected }

    func microphone(_ deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) -> MicrophoneListening {
        SystemDevices.notInTests()
        return MicrophoneSource(deviceID: deviceID, onAudio: onAudio, onLost: onLost)
    }
}

/// One microphone, from being listened to until it stops.
final class MicrophoneSource: DeviceSource, MicrophoneListening, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let onAudio: (CMSampleBuffer) -> Void
    private let samples = DispatchQueue(label: "com.roundbytes.notboringscreenshot.microphone.samples", qos: .userInteractive)

    init(deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) {
        self.onAudio = onAudio
        super.init(.audio, deviceID: deviceID, onLost: onLost)
    }

    override func makeOutput() -> AVCaptureOutput? {
        let output = AVCaptureAudioDataOutput()
        // As the movie takes it, whatever the device's own rate is.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: SoundTrack.rate, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: samples)
        return output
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
