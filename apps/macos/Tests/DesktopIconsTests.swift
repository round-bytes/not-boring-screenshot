import AppKit
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// What a capture of a display leaves out.
final class CaptureExclusionTests: XCTestCase {
    private let icons = Int(CGWindowLevelForKey(.desktopIconWindow))
    private let own = "com.example.shots"

    /// Two displays' icon windows, a Finder window, another app's window, a
    /// wallpaper, and two of this app's: a pin (kept) and the overlay.
    private var windows: [ListedWindow] {
        [ListedWindow(id: 1, owner: "com.apple.finder", layer: icons), ListedWindow(id: 2, owner: "com.apple.finder", layer: icons),
         ListedWindow(id: 3, owner: "com.apple.finder", layer: 0), ListedWindow(id: 4, owner: "com.example.other", layer: 0),
         ListedWindow(id: 5, owner: "com.apple.dock", layer: icons - 20),
         ListedWindow(id: 6, owner: own, layer: 3), ListedWindow(id: 7, owner: own, layer: 1000)]
    }

    private func left(_ windows: [ListedWindow], hidesIcons: Bool) -> [CGWindowID] {
        CaptureExclusions(windows: windows, ownApp: own, keptOwn: [6], hidesDesktopIcons: hidesIcons).remaining(of: windows).map(\.id)
    }

    func testIconWindowsAreExcludedFromTheFilterWhenTheSettingIsOn() {
        XCTAssertEqual(left(windows, hidesIcons: true), [3, 4, 5, 6], "Finder's own windows stay, on every display")
    }

    func testDesktopWidgetsGoWithTheIconsAndBannersStay() {
        let nc = "com.apple.notificationcenterui"
        let all = windows + [ListedWindow(id: 8, owner: nc, layer: icons + 2), ListedWindow(id: 9, owner: nc, layer: 23)]
        XCTAssertFalse(left(all, hidesIcons: true).contains(8), "the widget is left out")
        XCTAssertTrue(left(all, hidesIcons: true).contains(9), "a banner stays")
        XCTAssertTrue(left(all, hidesIcons: false).contains(8), "with the setting off widgets stay")
        let recording = CaptureExclusions(recording: all, ownApp: own, keptOwn: [], hidesDesktopIcons: true)
        XCTAssertEqual(recording.remaining(of: all).map(\.id).filter { $0 >= 8 }, [9])
    }

    func testWidgetsGoEvenWhenFinderHasNoIconWindow() {
        let all = [ListedWindow(id: 8, owner: "com.apple.notificationcenterui", layer: -1),
                   ListedWindow(id: 4, owner: "com.example.other", layer: 0)]
        XCTAssertEqual(left(all, hidesIcons: true), [4])
    }

    func testIconWindowsStayWhenTheSettingIsOff() {
        XCTAssertEqual(left(windows, hidesIcons: false), [1, 2, 3, 4, 5, 6])
    }

    func testUnidentifiableIconWindowsDoNotBlockTheCapture() {
        // Another system that puts them at another level, or no Finder at all.
        for unknown in [[ListedWindow(id: 1, owner: "com.apple.finder", layer: icons + 5), ListedWindow(id: 3, owner: "com.apple.finder", layer: 0)],
                        [ListedWindow(id: 1, owner: nil, layer: icons)], []] {
            let exclusions = CaptureExclusions(windows: unknown, ownApp: own, keptOwn: [], hidesDesktopIcons: true)
            XCTAssertEqual(exclusions.apps, [own], "as an ordinary capture")
            XCTAssertEqual(exclusions.remaining(of: unknown), unknown)
        }
    }
}

/// Hide Desktop Icons from the menu. Its windows are never shown under tests.
@MainActor
final class DesktopIconsTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var wallpaper: FakeWallpaper!
    private var displays: [DesktopDisplay] = []
    private var app: NotificationCenter!
    private var workspace: NotificationCenter!
    private var icons: DesktopIconsController!
    private let first = DesktopDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900), scale: 2)
    private let second = DesktopDisplay(id: 2, frame: CGRect(x: 1440, y: 0, width: 800, height: 600), scale: 1)

    override func setUp() async throws {
        suiteName = "DesktopIconsTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        wallpaper = FakeWallpaper(pointSize: CGSize(width: 40, height: 25))
        displays = [first, second]
        (app, workspace) = (NotificationCenter(), NotificationCenter())
        icons = DesktopIconsController(settings: settings, wallpaper: wallpaper, displays: { [unowned self] in displays },
                                       pictureFile: { _, _ in throw CaptureError.failed("none") }, notifications: app, workspace: workspace)
    }

    override func tearDown() async throws {
        icons = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func settle() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(30))                 // settings are followed on the next turn
        await icons.drawing?.value
    }

    private func color(_ id: CGDirectDisplayID) -> [Int]? {
        icons.covers[id]?.color.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
            .map { [$0.redComponent, $0.greenComponent, $0.blueComponent].map { Int(($0 * 255).rounded()) } }
    }

    func testToggleCreatesOneCoverPerDisplay() async {
        XCTAssertFalse(icons.isHidden)
        icons.toggle()
        await settle()
        XCTAssertTrue(icons.isHidden)
        XCTAssertEqual(Set(icons.covers.keys), [1, 2])
        XCTAssertEqual(icons.covers[1]?.frame, first.frame); XCTAssertEqual(icons.covers[2]?.frame, second.frame)
        XCTAssertEqual(Set(wallpaper.requests), [1, 2], "each its own desktop picture")
        XCTAssertNotNil(icons.covers[1]?.picture)
    }

    func testToggleOffRemovesTheCovers() async {
        icons.toggle()
        icons.toggle()                                             // before the pictures came
        await settle()
        XCTAssertFalse(icons.isHidden); XCTAssertTrue(icons.covers.isEmpty)
        let before = wallpaper.requests.count
        app.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await settle()
        XCTAssertTrue(icons.covers.isEmpty); XCTAssertEqual(wallpaper.requests.count, before, "nothing is drawn while off")
    }

    func testDisplayChangeRebuildsCovers() async {
        icons.toggle()
        await settle()
        let third = DesktopDisplay(id: 3, frame: CGRect(x: 0, y: 900, width: 640, height: 480), scale: 1)
        let moved = DesktopDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2)
        displays = [moved, third]
        app.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await settle()
        XCTAssertEqual(Set(icons.covers.keys), [1, 3])
        XCTAssertEqual(icons.covers[1]?.frame, moved.frame); XCTAssertEqual(icons.covers[3]?.frame, third.frame)
    }

    func testCoverWindowIsClickThroughAndBelowNormalWindows() async throws {
        icons.toggle()
        await settle()
        let cover = try XCTUnwrap(icons.covers[1])
        XCTAssertTrue(cover.ignoresMouseEvents)
        XCTAssertFalse(cover.canBecomeKey); XCTAssertFalse(cover.canHide, "Hide in the app's menu leaves it")
        XCTAssertGreaterThan(cover.level.rawValue, Int(CGWindowLevelForKey(.desktopIconWindow)))
        XCTAssertLessThan(cover.level, .normal)
        XCTAssertTrue(cover.collectionBehavior.isSuperset(of: [.canJoinAllSpaces, .stationary, .ignoresCycle]))
        XCTAssertFalse(cover.styleMask.contains(.titled))
        XCTAssertTrue(CaptureVisibility.appearsInCaptures(cover), "a capture shows the desktop as it looks")
    }

    func testPlainColorAndCustomImageCovers() async throws {
        settings.desktopCover = .plainColor
        icons.toggle()
        await settle()
        XCTAssertEqual(color(1), [0x1E, 0x1E, 0x1E]); XCTAssertNil(icons.covers[1]?.picture)
        XCTAssertEqual(wallpaper.requests, [])
        settings.desktopCoverColor = "#3366CC"
        await settle()
        XCTAssertEqual(color(1), [0x33, 0x66, 0xCC], "follows the setting while it is on")

        let folder = try makeTempFolder("DesktopIconsTests")
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("cover.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 64, height: 32), scale: 1, to: file)
        settings.desktopCoverImage = file
        settings.desktopCover = .customImage
        await settle()
        XCTAssertEqual(icons.covers[2]?.picture?.width, 64); XCTAssertEqual(wallpaper.requests, [])

        // The file is gone: the desktop picture, and without that the colour.
        settings.desktopCoverImage = folder.appendingPathComponent("gone.png")
        await settle()
        XCTAssertEqual(Set(wallpaper.requests), [1, 2]); XCTAssertEqual(icons.covers[2]?.picture?.width, 40)
        wallpaper.error = CaptureError.permissionDenied
        settings.desktopCover = .wallpaper
        await settle()
        XCTAssertNil(icons.covers[1]?.picture); XCTAssertEqual(color(1), [0x33, 0x66, 0xCC])
    }

    func testAnotherSpaceReadsTheWallpaperAgainUnlessKept() async {
        icons.toggle()
        await settle()
        XCTAssertEqual(wallpaper.requests.count, 2)
        workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        await settle()
        XCTAssertEqual(wallpaper.requests.count, 4)
        settings.keepCoverAcrossSpaces = true
        await settle()
        let before = wallpaper.requests.count
        workspace.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        await settle()
        XCTAssertEqual(wallpaper.requests.count, before)
    }

    /// The system draws the picture; the test only reads it back.
    func testTheCoverDrawsItsPictureOnScreen() throws {
        let cover = DesktopCoverWindow()
        cover.setFrame(CGRect(x: 0, y: 0, width: 60, height: 40), display: false)
        cover.draw(color: CGColor(gray: 0, alpha: 1), picture: makeTestImage())
        cover.alphaValue = 0
        cover.orderFrontRegardless()
        defer { cover.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let view = try XCTUnwrap(cover.contentView)
        let layer = try XCTUnwrap(view.layer?.sublayers?.first)
        XCTAssertNotNil(layer.contents); XCTAssertEqual(layer.frame, view.bounds)
        let context = try XCTUnwrap(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 240,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        view.layer?.render(in: context)
        let pixel = context.data!.assumingMemoryBound(to: UInt8.self) + (20 * 60 + 30) * 4
        XCTAssertGreaterThan(pixel[2], 200, "the picture's blue"); XCTAssertLessThan(pixel[0], 60)
    }

    // MARK: Menu and settings

    func testMenuItemShowsTheCheckmark() throws {
        let actions = FakeActions(isCloudAvailable: false)
        let menu = StatusMenuLayout.buildMenu(actions: actions)
        let item = try XCTUnwrap(menu.item(withTitle: "Hide Desktop Icons"))
        menu.update()
        XCTAssertEqual(item.state, .off)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        menu.update()
        XCTAssertTrue(actions.desktopIconsHidden); XCTAssertEqual(item.state, .on)
        XCTAssertEqual(menu.item(withTitle: "Capture Area")?.state, .off, "no other item is ever checked")
    }

    func testDesktopSettingsPersist() {
        let defaults = UserDefaults(suiteName: suiteName)!
        XCTAssertTrue(settings.hideDesktopIconsWhileCapturing); XCTAssertEqual(settings.desktopCover, .wallpaper)
        XCTAssertNil(settings.desktopCoverImage); XCTAssertEqual(settings.desktopCoverColor, "#1E1E1E"); XCTAssertFalse(settings.keepCoverAcrossSpaces)
        settings.hideDesktopIconsWhileCapturing = false; settings.desktopCover = .customImage; settings.keepCoverAcrossSpaces = true
        settings.desktopCoverImage = URL(fileURLWithPath: "/tmp/cover.png"); settings.desktopCoverColor = "#ABCDEF"
        let again = AppSettings(defaults: defaults)
        XCTAssertFalse(again.hideDesktopIconsWhileCapturing); XCTAssertEqual(again.desktopCover, .customImage); XCTAssertTrue(again.keepCoverAcrossSpaces)
        XCTAssertEqual(again.desktopCoverImage?.path, "/tmp/cover.png"); XCTAssertEqual(again.desktopCoverColor, "#ABCDEF")
        defaults.set("nonsense", forKey: "desktopCoverColor")
        XCTAssertEqual(AppSettings(defaults: defaults).desktopCoverColor, "#1E1E1E")
    }
}
