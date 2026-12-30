import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The tips that come with some captures.
@MainActor
final class QuickTipsTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        tmp = try makeTempFolder("QuickTipsTests")
        suiteName = "QuickTipsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    func testEachTipComesOnceSomeCapturesApart() {
        var shown: [QuickTip?] = []
        for _ in 0..<40 { shown.append(QuickTips(defaults: defaults).next(for: .image)) }
        XCTAssertEqual(shown.prefix(6).map { $0 != nil }, [false, false, true, false, false, true])
        XCTAssertEqual(shown.compactMap { $0 }, QuickTip.allCases)
    }

    func testARecordingGetsNoTipAboutPictures() {
        let tips = QuickTips(defaults: defaults)
        let shown = (0..<40).compactMap { _ in tips.next(for: .video) }
        XCTAssertEqual(shown, [.drag, .menu, .preview, .hide, .close, .history])
    }

    func testEveryTipHasSomethingBold() {
        for tip in QuickTip.allCases {
            XCTAssertTrue(tip.text.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized }, tip.rawValue)
            XCTAssertFalse(String(tip.text.characters).contains("*"), tip.rawValue)
        }
    }

    func testATipStandsOverTheTopCardWhereThereIsRoom() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875), card = CGRect(x: 40, y: 100, width: 210, height: 150)
        XCTAssertEqual(OverlayLayout.tipFrame(size: CGSize(width: 210, height: 157), over: card, visibleFrame: screen, side: .left),
                       CGRect(x: 40, y: 276, width: 210, height: 157))
        XCTAssertNil(OverlayLayout.tipFrame(size: CGSize(width: 210, height: 157), over: card.offsetBy(dx: 0, dy: 460), visibleFrame: screen, side: .left))
        let small = CGRect(x: 1232, y: 100, width: 168, height: 120)
        XCTAssertEqual(OverlayLayout.tipFrame(size: CGSize(width: 210, height: 157), over: small, visibleFrame: screen, side: .right)?.maxX, 1400)
    }

    func testTheTipGoesWithTheLastCard() throws {
        let settings = AppSettings(defaults: defaults)
        let actions = CaptureActions(settings: settings, pasteboard: makeTestPasteboard(), savePanel: FakeSavePanel()), hooks = FakeHooks(isCloudAvailable: false)
        let controller = QuickAccessController(settings: settings, actions: actions, hooks: hooks)
        controller.schedule = { _, _ in {} }
        controller.tips = QuickTips(defaults: defaults)
        for number in 1...3 {
            XCTAssertNil(controller.tipPanel)
            let id = UUID(), file = tmp.appendingPathComponent("\(number).png")
            try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
            controller.present(Capture(id: id, fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area, screenRect: nil,
                                       displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil))
        }
        XCTAssertEqual(controller.tipPanel?.tip, .drag)
        controller.closeAll()
        XCTAssertNil(controller.tipPanel)
    }

    func testRenderTheTips() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        for tip in QuickTip.allCases {
            let panel = QuickTipPanel(tip) {}
            let rep = try ScreenPhoto.picture(of: try XCTUnwrap(panel.contentView))
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("quicktip-\(tip.rawValue).png"))
        }
    }
}
