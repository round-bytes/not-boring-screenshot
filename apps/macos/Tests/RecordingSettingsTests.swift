import AVFoundation
import SwiftUI
import XCTest
@testable import NotBoringScreenshot

/// Settings › Recording: what it stores, and turning on what macOS has to
/// allow.
@MainActor
final class RecordingSettingsTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var microphones: FakeMicrophones!
    private var keys: FakeKeys!
    private var access: RecordingAccess!
    private var switches: RecordingSwitches!
    private var stored: AppSettings { AppSettings(defaults: UserDefaults(suiteName: suiteName)!) }

    override func setUp() async throws {
        suiteName = "RecordingSettingsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        microphones = FakeMicrophones(); keys = FakeKeys()
        access = RecordingAccess(.fake(microphones: microphones, keys: keys))
        switches = RecordingSwitches(settings: settings, access: access)
    }

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suiteName) }

    private func settle() async { for _ in 0..<50 { await Task.yield() } }

    func testRecordingDefaults() {
        XCTAssertEqual(settings.maxVideoResolution, .original); XCTAssertEqual(settings.videoFPS, .f60); XCTAssertFalse(settings.scaleRetinaVideosTo1x)
        XCTAssertTrue(settings.showCursorInRecordings); XCTAssertFalse(settings.highlightClicks); XCTAssertFalse(settings.showKeystrokes)
        XCTAssertEqual(settings.clickStyle, ClickStyle()); XCTAssertEqual(settings.keystrokeStyle, KeystrokeStyle())
        XCTAssertEqual(VideoResolution.allCases.map(\.maxHeight), [nil, 2160, 1440, 1080, 720, 480])
        XCTAssertEqual(VideoResolution.allCases.map(\.title), ["Original", "2160p", "1440p", "1080p", "720p", "480p"])
        XCTAssertEqual(VideoFPS.allCases.map(\.framesPerSecond), [60, 50, 48, 30, 25, 24, 15, 10])
        XCTAssertEqual(GIFSize.allCases.map(\.title), ["Original", "1200 × auto", "960 × auto", "800 × auto (default)", "640 × auto", "500 × auto", "480 × auto", "320 × auto", "256 × auto", "200 × auto"])
    }

    func testRecordingSettingsPersist() {
        settings.maxVideoResolution = .p1080; settings.videoFPS = .f24; settings.scaleRetinaVideosTo1x = true
        XCTAssertEqual(stored.maxVideoResolution, .p1080); XCTAssertEqual(stored.videoFPS, .f24); XCTAssertTrue(stored.scaleRetinaVideosTo1x)
        UserDefaults(suiteName: suiteName)!.set("f1000", forKey: "videoFPS")
        XCTAssertEqual(stored.videoFPS, .f60)
    }

    // MARK: What macOS has to allow

    func testWhatIsAllowedIsTurnedOnAtOnce() {
        for part in [RecordingPermission.microphone, .camera, .inputMonitoring] {
            switches.set(part, true)
            XCTAssertTrue(settings[keyPath: part.setting], "\(part)")
            switches.set(part, false)
            XCTAssertFalse(settings[keyPath: part.setting], "\(part)")
        }
        XCTAssertNil(switches.refused); XCTAssertEqual(keys.requests, 0); XCTAssertEqual(microphones.requests, 0)
    }

    func testTheMicrophoneIsAskedForFirst() async {
        microphones.status = .notDetermined
        switches.set(.microphone, true)
        XCTAssertFalse(settings.recordMicrophone, "not before the answer")
        await settle()
        XCTAssertEqual(microphones.requests, 1); XCTAssertTrue(settings.recordMicrophone); XCTAssertNil(switches.refused)
    }

    func testRefusedItStaysOffAndSaysWhy() async {
        microphones.status = .notDetermined; microphones.answer = false
        switches.set(.microphone, true)
        await settle()
        XCTAssertFalse(settings.recordMicrophone)
        XCTAssertEqual(switches.refused?.part, .microphone); XCTAssertEqual(switches.refused?.refusal, .refused)
        switches.set(.microphone, true)
        await settle()
        XCTAssertEqual(microphones.requests, 1); XCTAssertEqual(switches.refused?.refusal, .refused)
        switches.set(.microphone, false)
        XCTAssertNil(switches.refused, "nothing to explain any more")
    }

    /// Once while the app runs, wherever it was turned on.
    func testTheKeyboardIsAskedForOnceInTheWholeApp() async {
        (keys.isGranted, keys.isUndecided) = (false, true)
        switches.set(.inputMonitoring, true)
        await settle()
        XCTAssertEqual(keys.requests, 1); XCTAssertFalse(settings.showKeystrokes); XCTAssertEqual(switches.refused?.refusal, .asking)
        XCTAssertFalse(access.needsToAsk(.inputMonitoring), "in the record bar neither")
        switches.set(.inputMonitoring, true)
        await settle()
        XCTAssertEqual(keys.requests, 1); XCTAssertEqual(switches.refused?.refusal, .refused)
        keys.isGranted = true
        switches.set(.inputMonitoring, true)
        XCTAssertTrue(settings.showKeystrokes); XCTAssertNil(switches.refused)
    }

    func testTheAppHasOneOfThem() {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake(microphones: microphones, keys: keys))
        XCTAssertTrue(env.recordingFlow.chooser.access === env.recordingAccess)
    }

    // MARK: The field for the GIF's frames

    func testTheNumberFieldKeepsToItsRange() {
        var value = 15, changes = 0
        let number = PaneNumberField("GIF FPS", value: Binding(get: { value }, set: { value = $0; changes += 1 }), in: 5...30)
        let field = NSTextField(string: ""), coordinator = number.makeCoordinator()
        func type(_ text: String) {
            field.stringValue = text
            coordinator.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        }
        type(" 24 "); XCTAssertEqual(value, 24); XCTAssertEqual(field.stringValue, "24")
        type("99"); XCTAssertEqual(value, 30); XCTAssertEqual(field.stringValue, "30")
        type("120"); XCTAssertEqual(field.stringValue, "30", "though nothing changed")
        type("1"); XCTAssertEqual(value, 5); XCTAssertEqual(field.stringValue, "5")
        type("fast"); XCTAssertEqual(value, 5); XCTAssertEqual(field.stringValue, "5")
        XCTAssertEqual(changes, 3)
    }

    // MARK: The microphone popup

    func testTheMicrophonePopup() async {
        let devices = microphones.devices()
        XCTAssertEqual(MicrophoneChoice.options(devices).map(\.title), ["None", "System Default"] + devices.map(\.name))
        XCTAssertEqual(switches.microphone(among: devices), .none)
        switches.use(.device(devices[1].id))
        XCTAssertTrue(settings.recordMicrophone); XCTAssertEqual(settings.microphoneDeviceID, devices[1].id)
        XCTAssertEqual(switches.microphone(among: devices), .device(devices[1].id))
        XCTAssertEqual(switches.microphone(among: [devices[0]]), .standard, "what will be used while that one is unplugged")
        switches.use(.standard)
        XCTAssertTrue(settings.recordMicrophone); XCTAssertNil(settings.microphoneDeviceID)
        switches.use(.none)
        XCTAssertFalse(settings.recordMicrophone); XCTAssertEqual(switches.microphone(among: devices), .none)
        // Never asked for: choosing one asks.
        microphones.status = .notDetermined; microphones.answer = false
        switches.use(.standard)
        await settle()
        XCTAssertEqual(microphones.requests, 1); XCTAssertEqual(switches.microphone(among: devices), .none)
    }

    /// Building the window looks at nothing.
    func testThePaneDoesNotLookForMicrophones() {
        var looks = 0
        microphones.onLook = { looks += 1 }
        let env = AppEnvironment(settings: settings, permission: FakePermission(), inputs: .fake(microphones: microphones, keys: keys))
        let window = SettingsWindowController(environment: env)
        window.show(tab: .recording)
        XCTAssertEqual(window.selectedTabIdentifier, "recording"); XCTAssertEqual(looks, 0)
        window.close()
    }
}
