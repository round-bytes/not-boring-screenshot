import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Add Screenshot: the menu of the session's other captures, adding one from
/// its session file or from a file, the refusals, and reading an image the
/// session let go again after an undo. Built off screen; the menu is handed
/// to the test instead of being shown.
@MainActor
final class AddScreenshotTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = try makeTempFolder("AddScreenshotTests")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A solid `width` x `height` PNG of `color`, 1x.
    private func writePNG(_ name: String, width: Int, height: Int, color: CGColor) throws -> URL {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = folder.appendingPathComponent(name)
        try ImageFileWriter.writePNG(ctx.makeImage()!, scale: 1, to: url)
        return url
    }

    private func makeCapture(_ url: URL, width: Int, height: Int, age: TimeInterval) -> Capture {
        Capture(id: UUID(), fileURL: url, pixelSize: CGSize(width: width, height: height), scale: 1, kind: .area,
                screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date().addingTimeInterval(-age), savedURL: nil)
    }

    private struct Harness {
        let controller: EditorWindowController
        var menus: [NSMenu]
    }

    /// An editor on a grey 400 x 300 capture; `others` are the session's
    /// captures (oldest first) besides it.
    private func makeController(others: [Capture] = [], registry: EditorRegistry = EditorRegistry()) throws -> (EditorWindowController, () -> NSMenu?, () -> [String]) {
        let file = try writePNG("main.png", width: 400, height: 300, color: CGColor(gray: 0.5, alpha: 1))
        let main = makeCapture(file, width: 400, height: 300, age: 0)
        let controller = try EditorWindowController(capture: main, registry: registry, host: nil)
        addTeardownBlock { controller.close() }
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 1100, height: 720), display: false)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        var all = others
        all.insert(main, at: min(1, all.count))
        controller.sessionCaptures = { all }
        var menu: NSMenu?
        controller.presentAddScreenshotMenu = { shown, _ in menu = shown }
        var messages: [String] = []
        controller.showMessage = { messages.append($0) }
        return (controller, { menu }, { messages })
    }

    private func finalPixel(_ editor: Editor, x: Int, y: Int) throws -> [UInt8] {
        let size = editor.finalSize()
        var out = Data(count: Int(size.width) * Int(size.height) * 4)
        try editor.renderFinal(out: &out)
        let i = (y * Int(size.width) + x) * 4
        return Array(out[i..<i + 4])
    }

    // MARK: The menu

    func testMenuListsOtherSessionCapturesNewestFirst() throws {
        // Ten other captures, the newest last; one more whose file is gone.
        var others: [Capture] = []
        for n in 0..<10 {
            let url = try writePNG("other-\(n).png", width: 40, height: 30, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            others.append(makeCapture(url, width: 40, height: 30, age: TimeInterval(100 - n)))
        }
        let gone = makeCapture(folder.appendingPathComponent("gone.png"), width: 40, height: 30, age: 1)
        others.append(gone)
        let (controller, shownMenu, _) = try makeController(others: others)
        XCTAssertEqual(controller.topBar.visiblePanels, [.crop, .addScreenshot, .background], "the button is on show")
        controller.topBarTogglePanel(.addScreenshot)
        let menu = try XCTUnwrap(shownMenu(), "the button shows the menu")
        let listed = menu.items.compactMap { $0.representedObject as? UUID }
        XCTAssertEqual(listed, others[2..<10].reversed().map(\.id), "newest first, at most eight, not this one, not a missing file")
        XCTAssertTrue(menu.items.filter { $0.representedObject != nil }.allSatisfy { $0.image != nil }, "each with a thumbnail")
        let thumbnail = try XCTUnwrap(menu.items.first?.image)
        XCTAssertLessThanOrEqual(max(thumbnail.size.width, thumbnail.size.height), ChromeDrawing.menuThumbnailSide)
        XCTAssertEqual(menu.items.first?.title, AddScreenshot.title(for: others[9]), "its time")
        XCTAssertTrue(menu.items[menu.items.count - 2].isSeparatorItem)
        XCTAssertEqual(menu.items.last?.title, "From File…")
        // Alone in the session, the menu offers only a file.
        let (alone, aloneMenu, _) = try makeController()
        XCTAssertTrue(alone.perform(.addScreenshot), "⇧⌘I shows it too")
        XCTAssertEqual(aloneMenu()?.items.map(\.title), ["From File…"])
        XCTAssertEqual(alone.shortcuts.shortcut(for: .addScreenshot)?.displayString, "⇧⌘I")
        XCTAssertEqual(alone.shortcuts.shortcut(for: .addScreenshotFile)?.displayString, "⌘I")
        var asked = 0
        alone.chooseScreenshotFile = { _ in asked += 1 }
        XCTAssertTrue(alone.perform(.addScreenshotFile))
        XCTAssertEqual(asked, 1, "⌘I goes straight to the files")
        XCTAssertEqual(alone.topBar.panelButtons[.addScreenshot]?.body.toolTip, "Add Screenshot (⇧⌘I)")
        // While cropping there is no button and the key does nothing.
        alone.topBarTogglePanel(.crop)
        XCTAssertFalse(alone.topBar.visiblePanels.contains(.addScreenshot))
        XCTAssertFalse(alone.perform(.addScreenshot))
        XCTAssertFalse(alone.perform(.addScreenshotFile))
    }

    func testAddedImageComesFromTheSessionFile() throws {
        let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)
        let sessionFile = try writePNG("other.png", width: 40, height: 30, color: blue)
        var other = makeCapture(sessionFile, width: 40, height: 30, age: 10)
        // A saved copy with other pixels is never read.
        other = other.saved(at: try writePNG("saved.png", width: 40, height: 30, color: CGColor(red: 1, green: 0, blue: 0, alpha: 1)))
        let (controller, shownMenu, messages) = try makeController(others: [other])
        controller.topBarTogglePanel(.addScreenshot)
        let item = try XCTUnwrap(shownMenu()?.items.first { ($0.representedObject as? UUID) == other.id })
        controller.addScreenshotFromMenu(item)
        XCTAssertEqual(messages(), [])
        let editor = controller.editor
        XCTAssertEqual(editor.selectedShapeKind(), .image, "the image is selected")
        XCTAssertEqual(editor.tool(), .select, "with the Move tool")
        XCTAssertEqual(controller.addedImageSources[other.id.uuidString], sessionFile)
        // Right of the canvas, 24 points away, at its own size; the canvas grew.
        let size = editor.finalSize()
        XCTAssertEqual(size.width, 400 + 24 + 40)
        XCTAssertEqual(size.height, 300)
        let px = try finalPixel(editor, x: 444, y: 15)
        XCTAssertEqual(px[2], 255, "blue, from the session file: \(px)")
        XCTAssertLessThan(px[0], 10)
        XCTAssertEqual(try finalPixel(editor, x: 412, y: 15), [0, 0, 0, 255], "the gap is the canvas fill")
        XCTAssertTrue(editor.canUndo())
        // From File… reads the file chosen.
        let file = try writePNG("chosen.png", width: 20, height: 10, color: blue)
        controller.chooseScreenshotFile = { $0(file) }
        controller.addScreenshotFromFile(nil)
        XCTAssertEqual(controller.addedImageSources.values.filter { $0 == file }.count, 1)
        XCTAssertEqual(editor.finalSize().width, 400 + 24 + 40 + 24 + 20)
    }

    func testADroppedPictureLandsWhereItWasLetGo() throws {
        let file = try writePNG("drop.png", width: 40, height: 30, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        let (controller, _, messages) = try makeController()
        controller.canvas(controller.canvas, dropped: [file], at: FfiPoint(x: 200, y: 150))
        XCTAssertEqual(messages(), [])
        let editor = controller.editor
        XCTAssertEqual(editor.selectedShapeKind(), .image)
        XCTAssertEqual(editor.finalSize().width, 400, "inside the picture, the canvas stays")
        XCTAssertEqual(try finalPixel(editor, x: 200, y: 150)[2], 255)
        XCTAssertEqual(controller.addedImageSources.values.filter { $0 == file }.count, 1)
    }

    func testOnlyPicturesCanBeDropped() throws {
        let picture = try writePNG("drop.png", width: 4, height: 4, color: CGColor(gray: 0, alpha: 1))
        let other = folder.appendingPathComponent("notes.txt")
        try Data("words".utf8).write(to: other)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.writeObjects([other as NSURL])
        XCTAssertFalse(CanvasView.hasPicture(pasteboard))
        pasteboard.clearContents()
        pasteboard.writeObjects([other as NSURL, picture as NSURL])
        XCTAssertEqual(CanvasView.pictures(on: pasteboard).map(\.lastPathComponent), ["drop.png"])
        // A picture without a file is written to one.
        pasteboard.clearContents()
        pasteboard.setData(try Data(contentsOf: picture), forType: .png)
        let written = try XCTUnwrap(CanvasView.pictures(on: pasteboard).first)
        defer { try? FileManager.default.removeItem(at: written) }
        XCTAssertEqual(try Data(contentsOf: written), try Data(contentsOf: picture))
    }

    func testRefusalShowsAMessage() throws {
        let (controller, _, messages) = try makeController()
        let editor = controller.editor
        // Over 8192 pixels a side: refused before it is decoded.
        let wide = try writePNG("wide.png", width: 8193, height: 1, color: CGColor(gray: 0, alpha: 1))
        controller.chooseScreenshotFile = { $0(wide) }
        controller.addScreenshotFromFile(nil)
        XCTAssertEqual(messages(), ["Images over 8192 pixels on a side can’t be added."])
        // Not an image.
        let text = folder.appendingPathComponent("notes.png")
        try Data("not an image".utf8).write(to: text)
        controller.chooseScreenshotFile = { $0(text) }
        controller.addScreenshotFromFile(nil)
        XCTAssertEqual(messages().last, "notes.png could not be read as an image.")
        XCTAssertFalse(editor.canUndo(), "nothing changed")
        XCTAssertEqual(editor.finalSize().width, 400)
        // The thirteenth image.
        let small = try writePNG("small.png", width: 4, height: 4, color: CGColor(gray: 0, alpha: 1))
        controller.chooseScreenshotFile = { $0(small) }
        for _ in 0..<12 { controller.addScreenshotFromFile(nil) }
        XCTAssertEqual(messages().count, 2)
        controller.addScreenshotFromFile(nil)
        XCTAssertEqual(messages().last, "A screenshot can hold at most 12 added images.")
    }

    /// The menu finds Undo along the responder chain; the window answers the
    /// same selector from a list of its own, which is empty.
    func testTheEditMenusUndoReachesTheDrawings() throws {
        let (controller, _, _) = try makeController()
        let file = try writePNG("small.png", width: 4, height: 4, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        controller.chooseScreenshotFile = { $0(file) }
        controller.addScreenshotFromFile(nil)
        let window = try XCTUnwrap(controller.window)
        window.makeFirstResponder(controller.canvas)
        for (action, undoes) in [(#selector(EditorMenuActions.undo(_:)), true), (#selector(EditorMenuActions.redo(_:)), false)] {
            var responder = window.firstResponder
            while let next = responder, !next.responds(to: action) { responder = next.nextResponder }
            let item = NSMenuItem(title: "", action: action, keyEquivalent: "z")
            XCTAssertEqual((responder as? NSMenuItemValidation)?.validateMenuItem(item), true)
            NSApp.sendAction(action, to: responder, from: item)
            XCTAssertEqual(controller.editor.canUndo(), !undoes)
        }
    }

    func testUndoWhileTypingTakesBackTheTypingOnly() throws {
        let (controller, _, _) = try makeController()
        let file = try writePNG("small.png", width: 4, height: 4, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        controller.chooseScreenshotFile = { $0(file) }
        controller.addScreenshotFromFile(nil)
        let window = try XCTUnwrap(controller.window as? EditorWindow)
        let text = NSTextView(frame: CGRect(x: 0, y: 0, width: 100, height: 40))
        text.allowsUndo = true
        window.contentView?.addSubview(text)
        window.makeFirstResponder(text)
        text.insertText("abc", replacementRange: text.selectedRange())
        text.breakUndoCoalescing()
        window.undo(nil)
        XCTAssertEqual(text.string, "")
        XCTAssertTrue(controller.editor.canUndo(), "the drawings are as they were")
    }

    func testAnImageLetGoIsReadAgainAfterAnUndo() throws {
        let (controller, _, messages) = try makeController()
        let editor = controller.editor
        let file = try writePNG("small.png", width: 4, height: 4, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        controller.chooseScreenshotFile = { $0(file) }
        // Twelve images, each added and deleted; a thirteenth makes the
        // session let the first go.
        for _ in 0..<13 {
            controller.addScreenshotFromFile(nil)
            controller.canvas.delete(nil)
        }
        XCTAssertEqual(messages(), [])
        // Back to the first (25 steps: each add and delete, less the first
        // add): it is read again from its file.
        for _ in 0..<25 { controller.undo(nil) }
        XCTAssertTrue(editor.canUndo() && editor.hasAnnotations(), "the first image is back")
        XCTAssertEqual(editor.missingImages(), [], "and its pixels were read again")
        XCTAssertEqual(controller.addedImageSources.count, 13)
    }

    // MARK: Edited captures

    /// A blue 40 x 30 capture and its editor session.
    private func makeEdited(_ registry: EditorRegistry) throws -> (Capture, Editor, ImageCodec.Decoded) {
        let url = try writePNG("edited.png", width: 40, height: 30, color: CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        let other = makeCapture(url, width: 40, height: 30, age: 10)
        let session = try registry.session(for: other)
        return (other, session.editor, session.decoded)
    }

    private func blackOut(_ editor: Editor) {
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setRedactionStyle(style: .blackOut)
        _ = editor.setTool(tool: .redaction)
        _ = editor.pointerDown(p: FfiPoint(x: 0, y: 0), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerDrag(p: FfiPoint(x: 20, y: 20), m: none, zoom: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 20, y: 20), m: none, zoom: 1)
    }

    func testAddedEditedCaptureIncludesItsRedactions() throws {
        let registry = EditorRegistry()
        let (other, otherEditor, decoded) = try makeEdited(registry)
        blackOut(otherEditor)
        XCTAssertTrue(otherEditor.hasAnnotations())
        let (controller, _, messages) = try makeController(others: [other], registry: registry)
        controller.addScreenshot(other)
        XCTAssertEqual(try finalPixel(controller.editor, x: 424 + 10, y: 10), [0, 0, 0, 255], "the redaction, not what is under it")
        XCTAssertEqual(try finalPixel(controller.editor, x: 424 + 35, y: 25)[2], 255, "the rest of it")
        // After Done its file holds the same: neither redacted nor cropped twice.
        let first = try XCTUnwrap(controller.editor.selectedImage())
        try EditorExport.flatten(editor: otherEditor, decoded: decoded, to: other.fileURL)
        controller.addScreenshot(other)
        XCTAssertEqual(controller.editor.selectedImage(), first, "the same pixels")
        XCTAssertEqual(messages(), [])
    }

    func testAddedEditedCaptureKeepsItsCrop() throws {
        let registry = EditorRegistry()
        let (other, otherEditor, decoded) = try makeEdited(registry)
        _ = otherEditor.setTool(tool: .crop)
        _ = otherEditor.setCropSize(width: 20, height: 30)
        _ = otherEditor.applyCrop()
        let (controller, _, _) = try makeController(others: [other], registry: registry)
        controller.addScreenshot(other)
        XCTAssertEqual(controller.editor.finalSize().width, 400 + 24 + 20)
        let first = try XCTUnwrap(controller.editor.selectedImage())
        try EditorExport.flatten(editor: otherEditor, decoded: decoded, to: other.fileURL)
        controller.addScreenshot(other)
        XCTAssertEqual(controller.editor.selectedImage(), first, "cropped once, not twice")
    }

    func testAnEditedCaptureLetGoComesBackWithItsRedactions() throws {
        let registry = EditorRegistry()
        let (other, otherEditor, _) = try makeEdited(registry)
        blackOut(otherEditor)
        let (controller, _, _) = try makeController(others: [other], registry: registry)
        controller.addScreenshot(other)
        controller.canvas.delete(nil)
        let file = try writePNG("small.png", width: 4, height: 4, color: CGColor(gray: 0.2, alpha: 1))
        controller.chooseScreenshotFile = { $0(file) }
        for _ in 0..<12 {
            controller.addScreenshotFromFile(nil)
            controller.canvas.delete(nil)
        }
        XCTAssertFalse(controller.editor.hasImage(id: other.id.uuidString), "let go")
        for _ in 0..<25 { controller.undo(nil) }
        XCTAssertEqual(controller.editor.missingImages(), [])
        XCTAssertEqual(try finalPixel(controller.editor, x: 424 + 10, y: 10), [0, 0, 0, 255])
        XCTAssertEqual(try finalPixel(controller.editor, x: 424 + 35, y: 25)[2], 255)
    }
}
