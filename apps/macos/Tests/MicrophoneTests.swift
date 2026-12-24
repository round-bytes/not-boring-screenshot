import AVFoundation
import CoreMedia
import Security
import XCTest
@testable import NotBoringScreenshot

/// Microphones that are not there: nothing in the tests asks for or listens
/// to a real one.
final class FakeMicrophones: MicrophoneProviding {
    var status = AVAuthorizationStatus.authorized
    /// What the user answers.
    var answer = true
    /// Whether the system remembers a refusal.
    var remembersRefusal = true
    var whileAsking: (@MainActor () async -> Void)?
    /// Someone wants to know what is connected.
    var onLook: (() -> Void)?
    private(set) var requests = 0
    var connected = [InputDevice(id: "built-in", name: "Built-in Microphone"), InputDevice(id: "usb", name: "USB Microphone")]
    var startError: Error?
    private(set) var opened: [FakeMicrophone] = []

    func request() async -> Bool {
        requests += 1
        await whileAsking?()
        if answer || remembersRefusal { status = answer ? .authorized : .denied }
        return answer
    }

    func devices() -> [InputDevice] {
        onLook?()
        return connected
    }

    func microphone(_ deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) -> MicrophoneListening {
        let microphone = FakeMicrophone(deviceID: deviceID, onAudio: onAudio, onLost: onLost)
        microphone.startError = startError
        opened.append(microphone)
        return microphone
    }
}

final class FakeMicrophone: MicrophoneListening {
    let deviceID: String?
    let onAudio: (CMSampleBuffer) -> Void, onLost: () -> Void
    var startError: Error?
    private(set) var isRunning = false

    init(deviceID: String?, onAudio: @escaping (CMSampleBuffer) -> Void, onLost: @escaping () -> Void) {
        (self.deviceID, self.onAudio, self.onLost) = (deviceID, onAudio, onLost)
    }

    func start() async throws {
        if let startError { throw startError }
        isRunning = true
    }

    func stop() async { isRunning = false }
}

/// The permission, the clocks and what the app is signed with.
@MainActor
final class MicrophoneTests: XCTestCase {
    func testTheSystemIsAskedOnce() async {
        let microphones = FakeMicrophones()
        microphones.status = .notDetermined; microphones.answer = false; microphones.remembersRefusal = false
        let access = DeviceAccess(microphones)
        XCTAssertTrue(access.needsToAsk); XCTAssertFalse(access.isAllowed)
        XCTAssertEqual(microphones.requests, 0, "not by looking")
        await access.ask()
        XCTAssertEqual(microphones.requests, 1)
        XCTAssertFalse(access.needsToAsk, "even when the system would ask again"); XCTAssertFalse(access.isAllowed)
        await access.ask()
        XCTAssertEqual(microphones.requests, 1)
        // Allowed in System Settings meanwhile.
        microphones.status = .authorized
        XCTAssertTrue(access.isAllowed)

        for status in [AVAuthorizationStatus.authorized, .denied, .restricted] {
            microphones.status = status
            let access = DeviceAccess(microphones)
            XCTAssertFalse(access.needsToAsk, "\(status.rawValue)")
            await access.ask()
        }
        XCTAssertEqual(microphones.requests, 1, "there was nothing to ask")
    }

    func testSoundIsMovedToTheScreensClock() throws {
        // A device's clock, eleven minutes behind the Mac's.
        let host = CMClockGetHostTimeClock()
        var made: CMTimebase?
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: host, timebaseOut: &made)
        let device = try XCTUnwrap(made)
        let behind = CMTime(value: 660, timescale: 1), start = CMClockGetTime(host)
        CMTimebaseSetRateAndAnchorTime(device, rate: 1, anchorTime: start - behind, immediateSourceTime: start)
        let sample = try TestMedia.sound(at: start - behind + CMTime(value: 1, timescale: 2), channels: [[0.1, 0.2, 0.3]])
        let moved = try XCTUnwrap(MicrophoneSource.onHostClock(sample, from: device))
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(moved).seconds, start.seconds + 0.5, accuracy: 0.001)
        XCTAssertEqual(CMSampleBufferGetNumSamples(moved), 3)
        XCTAssertEqual(CMSampleBufferGetDuration(moved).seconds, 3.0 / 48000, accuracy: 0.000001)
        let same = try XCTUnwrap(MicrophoneSource.onHostClock(sample, from: host))
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(same), CMSampleBufferGetPresentationTimeStamp(sample))
    }

    // MARK: Signing

    func testEntitlementsFileListsAudioInputAndCamera() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "NotBoringScreenshot", withExtension: "entitlements"))
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Bool]
        XCTAssertEqual(list, ["com.apple.security.device.audio-input": true, "com.apple.security.device.camera": true], "only what is used")
    }

    /// The tests run inside the app, signed as it is.
    func testTheAppIsSignedForTheMicrophoneAndTheCamera() throws {
        let app = try XCTUnwrap(SecTaskCreateFromSelf(nil))
        func has(_ name: String) -> Bool { SecTaskCopyValueForEntitlement(app, name as CFString, nil) as? Bool ?? false }
        XCTAssertTrue(has("com.apple.security.device.audio-input")); XCTAssertTrue(has("com.apple.security.device.camera"))
        // Without them the system ends the app instead of asking.
        for key in ["NSMicrophoneUsageDescription", "NSCameraUsageDescription"] {
            let why = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
            XCTAssertEqual(why.filter { $0 == "." }.count, 1, "one sentence for the system's question: \(why)")
        }
    }
}
