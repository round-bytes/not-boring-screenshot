import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Opens the app's menus over a plain picture and photographs them: a menu
/// cannot be drawn without a screen. Skipped unless `NBS_MENU_PHOTO_DIR` is
/// set, since each one shows on the screen for a moment.
@MainActor
final class MenuPhotoTests: XCTestCase {
    private var tmp: URL!
    private var folder: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_MENU_PHOTO_DIR"] else { throw XCTSkip("NBS_MENU_PHOTO_DIR is not set") }
        folder = URL(fileURLWithPath: path)
        tmp = try makeTempFolder("MenuPhotoTests")
    }

    override func tearDown() async throws {
        if let tmp { try? FileManager.default.removeItem(at: tmp) }
    }

    private func menuWindow() -> (id: CGWindowID, bounds: CGRect)? {
        let all = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        for window in all where window[kCGWindowOwnerPID as String] as? pid_t == getpid() {
            guard window[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow)),
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let bounds = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  bounds.height > 40 else { continue }
            return (id, bounds)
        }
        return nil
    }

    private func save(_ menu: NSMenu, as name: String) throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let backdrop = NSWindow(contentRect: CGRect(x: screen.visibleFrame.midX - 350, y: screen.visibleFrame.midY - 450, width: 700, height: 900),
                                styleMask: .borderless, backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.level = .floating
        let gradient = CAGradientLayer()
        gradient.colors = [NSColor(srgbRed: 0.36, green: 0.5, blue: 0.68, alpha: 1).cgColor, NSColor(srgbRed: 0.33, green: 0.42, blue: 0.2, alpha: 1).cgColor]
        let view = NSView()
        view.layer = gradient
        view.wantsLayer = true
        backdrop.contentView = view
        backdrop.orderFrontRegardless()
        defer { backdrop.close() }

        menu.appearance = NSAppearance(named: .darkAqua)
        var photo: CGImage?
        let timer = Timer(timeInterval: 0.5, repeats: false) { [self] _ in
            MainActor.assumeIsolated {
                if let window = menuWindow() {
                    photo = ScreenPhoto.photograph([window.id, CGWindowID(backdrop.windowNumber)], in: window.bounds)
                }
                menu.cancelTrackingWithoutAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .eventTracking)
        menu.popUp(positioning: nil, at: CGPoint(x: 200, y: 800), in: view)
        timer.invalidate()
        let image = try XCTUnwrap(photo, "no picture of \(name)")
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: folder.appendingPathComponent("menu-\(name).png"))
    }

    private func capture(_ media: MediaType = .image) throws -> Capture {
        let id = UUID(), file = tmp.appendingPathComponent("\(id).\(media.fileExtension)")
        try ImageFileWriter.writePNG(makeTestImage(width: 400, height: 300), scale: 1, to: file)
        return Capture(id: id, fileURL: file, pixelSize: CGSize(width: 400, height: 300), scale: 1, kind: media == .image ? .area : .recording,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil, media: media,
                       duration: media == .image ? nil : 30)
    }

    func testPhotographTheMenuBarMenu() throws {
        let actions = FakeActions(isCloudAvailable: false)
        try save(StatusMenuLayout.buildMenu(actions: actions), as: "bar")
        actions.canOpenFromClipboard = true
        try save(StatusMenuLayout.buildMenu(actions: actions), as: "bar-clipboard")
        withExtendedLifetime(actions) {}
    }

    func testPhotographTheShapeMenu() throws {
        let controls = SizeControls(style: .row)
        try save(controls.aspect.menu(), as: "shape")
        withExtendedLifetime(controls) {}
    }

    func testPhotographTheRedactionStyles() throws {
        let bar = EditorTopBar(frame: NSRect(x: 0, y: 0, width: 990, height: 52))
        bar.update(EditorChromeTests.state(.redaction))
        try save(bar.redactionStylePill.menu(), as: "redaction")
    }

    func testPhotographTheHistoryMenus() throws {
        let history = HistoryStore(root: tmp.appendingPathComponent("History"), retention: { .day3 })
        let picture = try capture(), movie = try capture(.video)
        for item in [picture, movie] { history.record(item) }
        let window = HistoryWindowController(history: history, retention: { .day3 }, setRetention: { _ in }, perform: { _, _ in }, openSettings: {})
        defer { window.close() }
        window.show()
        try save(window.moreMenu(), as: "history-more")
        try save(window.menu(for: picture.id), as: "history-picture")
        try save(window.menu(for: movie.id), as: "history-recording")
    }

    func testPhotographThePinMenu() throws {
        let name = "MenuPhotoTests.\(UUID().uuidString)", permission = FakePermission()
        defer { UserDefaults().removePersistentDomain(forName: name) }
        permission.isGranted = true
        let env = AppEnvironment(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: name))), permission: permission)
        env.pins.pointerLocation = { CGPoint(x: -99_999, y: -99_999) }
        env.pins.giveKeyboard = { _ in }
        env.pins.dragCopies = DragCopyJanitor(store: CaptureStore(root: tmp.appendingPathComponent("Captures")), schedule: { _, _ in })
        defer { env.closeAllPinned() }
        env.pin(try capture())
        env.pin(try capture())
        try save(try XCTUnwrap(env.pins.panels.last).contextMenu(), as: "pin")
    }
}
