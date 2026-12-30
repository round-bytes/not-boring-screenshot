import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Closing the editor with something drawn that no picture holds yet.
@MainActor
final class SaveQuestionTests: XCTestCase {
    private final class Host: EditorHost {
        let isCloudAvailable = false
        /// Whether Save works.
        var saves = true
        var saved = 0
        func regularWindowDidOpen() {}
        func regularWindowDidClose() {}
        func editorDidFlatten(_ capture: Capture) {}
        func editorCopy(_ capture: Capture) {}
        func editorSave(_ capture: Capture, askingWhere: Bool) -> Capture? {
            guard saves else { return nil }
            saved += 1
            return capture.saved(at: capture.fileURL)
        }
        func editorUpload(_ capture: Capture) {}
        func editorPin(_ capture: Capture) {}
        func editorDragCopy(_ capture: Capture) -> URL? { nil }
        func editorDragEnded(_ capture: Capture, succeeded: Bool) {}
        func showError(_ message: String) {}
    }

    private let host = Host()
    private var folder: URL!
    private var answers: [(SaveAnswer) -> Void] = []
    private var closed = 0

    override func setUp() async throws { folder = try makeTempFolder("SaveQuestionTests") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func makeEditor(width: Int = 200, height: Int = 100) throws -> EditorWindowController {
        let file = folder.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: width, height: height), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: width, height: height), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let controller = try EditorWindowController(capture: capture, registry: EditorRegistry(), host: host,
                                                    screens: [NSRect(x: 0, y: 0, width: 1470, height: 900)])
        controller.askToSave = { [weak self] _, answer in self?.answers.append(answer) }
        controller.onClose = { [weak self] in self?.closed += 1 }
        return controller
    }

    private func draw(in controller: EditorWindowController) {
        let none = Modifiers(shift: false, option: false, command: false), editor = controller.editor
        XCTAssertTrue(controller.perform(.toolRectangle))
        _ = editor.pointerDown(p: FfiPoint(x: 20, y: 20), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerDrag(p: FfiPoint(x: 90, y: 70), m: none, zoom: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 90, y: 70), m: none, zoom: 1)
    }

    private func asksToClose(_ controller: EditorWindowController) throws -> Bool {
        let before = answers.count
        let closes = controller.windowShouldClose(try XCTUnwrap(controller.window))
        XCTAssertEqual(closes, answers.count == before, "it closes or it asks")
        return !closes
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition())
    }

    func testNothingChangedClosesAtOnce() throws {
        let controller = try makeEditor()
        XCTAssertTrue(controller.perform(.toolArrow), "choosing a tool changes nothing")
        XCTAssertFalse(try asksToClose(controller))
    }

    func testAChangeTakenBackClosesAtOnce() throws {
        let controller = try makeEditor()
        draw(in: controller)
        XCTAssertTrue(controller.hasChanges)
        controller.undo(nil)
        XCTAssertFalse(controller.hasChanges)
        XCTAssertFalse(try asksToClose(controller))
    }

    func testCancelKeepsTheWindowAndTheDrawing() throws {
        let controller = try makeEditor()
        draw(in: controller)
        XCTAssertTrue(try asksToClose(controller))
        XCTAssertFalse(controller.windowShouldClose(try XCTUnwrap(controller.window)))
        XCTAssertEqual(answers.count, 1, "asked once")
        answers[0](.cancel)
        XCTAssertEqual(closed, 0)
        XCTAssertTrue(controller.hasChanges)
        XCTAssertTrue(try asksToClose(controller), "and asked again the next time")
    }

    func testDontSaveDropsTheChanges() throws {
        let controller = try makeEditor()
        draw(in: controller)
        XCTAssertTrue(try asksToClose(controller))
        answers[0](.discard)
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(controller.hasChanges)
        XCTAssertEqual(host.saved, 0)
    }

    func testSaveWritesAndCloses() async throws {
        let controller = try makeEditor()
        draw(in: controller)
        XCTAssertTrue(try asksToClose(controller))
        answers[0](.save)
        try await waitUntil { closed == 1 }
        XCTAssertEqual(host.saved, 1)
        XCTAssertFalse(controller.hasChanges)
    }

    func testAFailedSaveKeepsTheWindow() async throws {
        host.saves = false
        let controller = try makeEditor()
        draw(in: controller)
        XCTAssertTrue(try asksToClose(controller))
        answers[0](.save)
        try await waitUntil { !controller.hasChanges }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(closed, 0)
    }

    func testTheQuestion() {
        let alert = SaveQuestion.alert()
        XCTAssertEqual(alert.buttons.map(\.title), ["Save", "Don’t Save", "Cancel"])
        XCTAssertEqual(alert.buttons[0].keyEquivalent, "\r")
        XCTAssertEqual(alert.buttons[2].keyEquivalent, "\u{1b}")
    }

    func testRenderTheQuestion() throws {
        guard ScreenPhoto.isOn, let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("photographed on the screen only")
        }
        let controller = try makeEditor(width: 900, height: 560)
        draw(in: controller)
        let window = try XCTUnwrap(controller.window), alert = SaveQuestion.alert()
        window.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        alert.beginSheetModal(for: window)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        defer { window.endSheet(alert.window); window.orderOut(nil) }
        // The sheet's dimming and shadow may be windows of their own.
        let shown = NSApp.windows.filter { $0.isVisible && $0.windowNumber > 0 && $0 !== window && $0.frame.intersects(window.frame) }
        let rep = try ScreenPhoto.photograph([window] + shown, in: window.frame)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("save-question.png"))
    }
}
