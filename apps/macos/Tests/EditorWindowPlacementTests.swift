import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The editor window opens at one size whatever the capture, remembers
/// where the user left it, and cascades a second editor.
@MainActor
final class EditorWindowPlacementTests: XCTestCase {
    private var folder: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    /// One large screen and one small one to its right.
    private let screens = [NSRect(x: 0, y: 0, width: 2560, height: 1415), NSRect(x: 2560, y: 0, width: 1280, height: 775)]
    /// The editor's title bar and unified toolbar.
    private let chrome = NSSize(width: 0, height: 80)

    override func setUp() async throws {
        folder = try makeTempFolder("EditorWindowPlacementTests")
        suiteName = "EditorWindowPlacementTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.hasCompletedOnboarding = true
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func capture(width: Int, height: Int, scale: CGFloat = 1) throws -> Capture {
        let file = folder.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: width, height: height), scale: scale, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: width, height: height), scale: scale, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    /// How much larger an editor's frame is than its content.
    private func chrome(of controller: EditorWindowController) -> NSSize {
        guard let window = controller.window, let content = window.contentView?.frame.size else { return .zero }
        return NSSize(width: window.frame.width - content.width, height: window.frame.height - content.height)
    }

    private func editor(_ capture: Capture, settings: AppSettings? = nil, newest: NSRect? = nil,
                        screens: [NSRect]? = nil) throws -> EditorWindowController {
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil,
                                                    settings: settings, newestOpenEditor: newest,
                                                    screens: screens ?? self.screens)
        addTeardownBlock { controller.close() }
        return controller
    }

    func testEditorWindowSizeDoesNotDependOnTheCapture() throws {
        let tiny = try editor(capture(width: 60, height: 40))
        let huge = try editor(capture(width: 5000, height: 3000, scale: 2))
        let tinyFrame = try XCTUnwrap(tiny.window?.frame)
        let hugeFrame = try XCTUnwrap(huge.window?.frame)
        XCTAssertEqual(tinyFrame.size, hugeFrame.size)
        XCTAssertEqual(tinyFrame, hugeFrame, "both centred on the screen under the pointer")
        let content = try XCTUnwrap(tiny.window?.contentView?.frame.size)
        XCTAssertEqual(content, EditorWindowPlacement.defaultContentSize, "1100 × 720 points of content")
        XCTAssertEqual(tinyFrame.midX, screens[0].midX, accuracy: 1)
        XCTAssertEqual(tinyFrame.midY, screens[0].midY, accuracy: 1)

        // On a small screen the default is capped at 85% of it, never below
        // the minimum size.
        let small = [NSRect(x: 0, y: 0, width: 1024, height: 640)]
        let capped = try XCTUnwrap(editor(capture(width: 60, height: 40), screens: small).window?.frame)
        XCTAssertEqual(capped.width, (1024 * 0.85).rounded(.down))
        XCTAssertEqual(capped.height, max((640 * 0.85).rounded(.down), EditorWindowController.minimumSize.height))
        let tinyScreen = [NSRect(x: 0, y: 0, width: 600, height: 400)]
        let floor = try XCTUnwrap(editor(capture(width: 60, height: 40), screens: tinyScreen).window?.frame)
        XCTAssertEqual(floor.size, EditorWindowController.minimumSize)

        // The capture sits at fit zoom inside, never above 100%, centred.
        for (controller, actual) in [(tiny, true), (huge, false)] {
            controller.window?.contentView?.layoutSubtreeIfNeeded()
            let viewport = try XCTUnwrap(controller.canvas.viewport)
            if actual {
                XCTAssertEqual(viewport.zoom, viewport.actualSizeZoom, "a small capture is shown at 100%")
            } else {
                XCTAssertLessThan(viewport.zoom, viewport.actualSizeZoom, "a large one is fitted")
            }
            let shown = CGSize(width: viewport.imageSize.width * viewport.zoom, height: viewport.imageSize.height * viewport.zoom)
            let left = -viewport.offset.x * viewport.zoom
            let bottom = -viewport.offset.y * viewport.zoom
            XCTAssertEqual(left, (controller.canvas.bounds.width - shown.width) / 2, accuracy: 1, "centred across")
            XCTAssertEqual(bottom, (controller.canvas.bounds.height - shown.height) / 2, accuracy: 1, "centred down")
        }
    }

    func testStoredFrameIsReusedAndAnOffscreenOneIsIgnored() throws {
        let first = try editor(capture(width: 60, height: 40), settings: settings)
        XCTAssertNil(settings.editorWindowFrame, "placing the window is not the user's doing")
        first.show()
        let moved = NSRect(x: 300, y: 200, width: 900, height: 640)
        first.window?.setFrame(moved, display: false)
        XCTAssertEqual(settings.editorWindowFrame, moved, "a move or resize after it is shown is remembered")

        let again = try editor(capture(width: 5000, height: 3000, scale: 2), settings: settings)
        XCTAssertEqual(again.window?.frame, moved, "the next editor opens where the user left the last one")

        // On the second screen, partly off its edge: pulled onto it.
        settings.editorWindowFrame = NSRect(x: 3000, y: 300, width: 900, height: 600)
        let edge = try XCTUnwrap(editor(capture(width: 60, height: 40), settings: settings).window?.frame)
        XCTAssertEqual(edge, NSRect(x: 2560 + 1280 - 900, y: 175, width: 900, height: 600))

        let fallback = EditorWindowPlacement(screens: screens, stored: nil, newestOpenEditor: nil)
            .defaultFrame(chrome: chrome(of: first), minimum: EditorWindowController.minimumSize)
        for stale in [NSRect(x: 9000, y: 4000, width: 900, height: 640),       // a display that is gone
                      NSRect(x: 2600, y: 0, width: 1500, height: 900),         // larger than its screen
                      NSRect(x: 100, y: 100, width: 200, height: 100)] {        // below the minimum
            settings.editorWindowFrame = stale
            let frame = try XCTUnwrap(editor(capture(width: 60, height: 40), settings: settings).window?.frame)
            XCTAssertEqual(frame, fallback, "\(stale) is ignored")
        }

        // A resize that is not live (the zoom button, tiling) is remembered too.
        settings.editorWindowFrame = nil
        let reopened = try editor(capture(width: 60, height: 40), settings: settings)
        reopened.show()
        reopened.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: reopened.window))
        XCTAssertEqual(settings.editorWindowFrame, reopened.window?.frame)
    }

    func testSecondEditorIsOffset() throws {
        let first = try editor(capture(width: 60, height: 40))
        let firstFrame = try XCTUnwrap(first.window?.frame)
        let second = try XCTUnwrap(editor(capture(width: 5000, height: 3000, scale: 2), newest: firstFrame).window?.frame)
        XCTAssertEqual(second.size, firstFrame.size)
        XCTAssertEqual(second.minX, firstFrame.minX + 24, "24 points right")
        XCTAssertEqual(second.maxY, firstFrame.maxY - 24, "24 points down")

        // Against the screen's bottom-right corner it stays on the screen.
        let corner = NSRect(x: 2560 - 1100, y: 0, width: 1100, height: 760)
        let clamped = EditorWindowPlacement(screens: screens, stored: nil, newestOpenEditor: corner)
            .frame(chrome: chrome, minimum: EditorWindowController.minimumSize)
        XCTAssertTrue(screens[0].contains(clamped), "\(clamped)")

        // Through the app: the second editor opened while the first is open
        // cascades; once both close, the next one is not offset.
        let env = AppEnvironment(settings: settings, permission: FakePermission())
        let a = try capture(width: 60, height: 40), b = try capture(width: 80, height: 50), c = try capture(width: 90, height: 50)
        env.annotate(a)
        env.annotate(b)
        let editorA = try XCTUnwrap(env.openEditor(for: a.id)), editorB = try XCTUnwrap(env.openEditor(for: b.id))
        let frameA = try XCTUnwrap(editorA.window?.frame), frameB = try XCTUnwrap(editorB.window?.frame)
        XCTAssertEqual(frameB.minX, frameA.minX + 24)
        XCTAssertEqual(frameB.maxY, frameA.maxY - 24)
        editorB.close()
        editorA.close()
        XCTAssertNil(env.openEditor(for: a.id))
        // Worked out just before opening, from the real screens (the pointer
        // may have moved to another display meanwhile).
        let expected = EditorWindowPlacement(screens: EditorWindowPlacement.currentScreens(),
                                             stored: settings.editorWindowFrame, newestOpenEditor: nil)
            .frame(chrome: chrome(of: editorA), minimum: EditorWindowController.minimumSize)
        env.annotate(c)
        let editorC = try XCTUnwrap(env.openEditor(for: c.id))
        defer { editorC.close() }
        XCTAssertEqual(editorC.window?.frame, expected, "no editor open: not offset")
    }
}
