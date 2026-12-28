import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The Background preset applied to screenshots as they are taken.
@MainActor
final class PresetBackdropTests: XCTestCase {
    private var tmp: URL!
    private var suite: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var selection: FakeSelection!
    private var presenter: FakePresenter!

    override func setUp() async throws {
        tmp = try makeTempFolder("PresetBackdropTests")
        suite = "PresetBackdropTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        capturer = FakeCapturer()
        selection = FakeSelection()
        presenter = FakePresenter()
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: tmp)
    }

    private let red = FfiBackground(fill: .color(color: FfiColor(r: 255, g: 0, b: 0, a: 255)), padding: 10, inset: 0,
                                    autoBalance: false, shadow: 0, corners: 0,
                                    alignment: FfiAlignment(h: .center, v: .center), ratio: .auto)

    private func coordinator(preset: PresetBackdrop?) -> CaptureCoordinator {
        let permission = FakePermission()
        permission.isGranted = true
        return CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(), selection: selection,
            presenter: presenter, errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")),
            settings: settings, actions: CaptureActions(settings: settings, pasteboard: .withUniqueName(), savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            backgroundPreset: { _ in preset })
    }

    /// The test capture is 20 × 10 pixels at 2x.
    func testTheBackgroundIsDrawnAtTheCapturesScale() throws {
        let drawn = try PresetBackdrop(background: red).applied(to: CapturedImage(image: makeTestImage(), scale: 2))
        XCTAssertEqual(drawn.image.width, 20 + 2 * 20)
        XCTAssertEqual(drawn.image.height, 10 + 2 * 20)
        XCTAssertEqual(drawn.scale, 2)
        let corner = try XCTUnwrap(NSBitmapImageRep(cgImage: drawn.image).colorAt(x: 1, y: 1))
        XCTAssertGreaterThan(corner.redComponent, 0.9)
        XCTAssertLessThan(corner.greenComponent, 0.1)
    }

    func testAScreenshotGoesOnThePreset() async {
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 10, height: 5), displayID: 1,
                                 screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        await coordinator(preset: PresetBackdrop(background: red)).start(.area)
        XCTAssertEqual(presenter.presented.first?.pixelSize, CGSize(width: 60, height: 50))
    }

    func testShiftSkipsItOnce() async {
        selection.result = .area(rect: CGRect(x: 0, y: 0, width: 10, height: 5), displayID: 1,
                                 screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        selection.modifiersAtEnd = [.shift]
        await coordinator(preset: PresetBackdrop(background: red)).start(.area)
        XCTAssertEqual(presenter.presented.first?.pixelSize, CGSize(width: 20, height: 10))
    }

    func testAFullscreenShortcutWithShiftStillUsesIt() async {
        await coordinator(preset: PresetBackdrop(background: red)).start(.fullscreen)
        XCTAssertEqual(presenter.presented.first?.pixelSize, CGSize(width: 60, height: 50))
    }

    func testWithoutAPresetNothingChanges() async {
        await coordinator(preset: nil).start(.fullscreen)
        XCTAssertEqual(presenter.presented.first?.pixelSize, CGSize(width: 20, height: 10))
    }

    func testTheChoiceIsKept() {
        let id = UUID()
        settings.screenshotBackgroundPreset = id
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suite)!).screenshotBackgroundPreset, id)
    }
}
