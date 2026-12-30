import AppKit
import KeyboardShortcuts
import XCTest
@testable import NotBoringScreenshot

/// A key press as AppKit would deliver it.
func keyEvent(_ characters: String, _ modifiers: NSEvent.ModifierFlags = [], keyCode: UInt16 = 0) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
                     characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)!
}

/// Global shortcuts kept in memory.
@MainActor
final class MemoryShortcutStore: ShortcutStoring {
    var values: [String: KeyboardShortcuts.Shortcut] = [:]
    func shortcut(for name: KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? { values[name.rawValue] }
    func setShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name) { values[name.rawValue] = shortcut }
}

@MainActor
final class ShortcutsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "ShortcutsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }

    private func store(cloud: Bool = false) -> LocalShortcutStore {
        LocalShortcutStore(defaults: defaults, isCloudAvailable: cloud)
    }

    // MARK: Editor store

    func testEditorDefaultsMatchTheChecklist() {
        let s = store()
        let expected: [EditorCommand: String?] = [
            .copyObject: "⌘C", .duplicateObject: "⌘D", .save: "⌘S", .saveAs: "⇧⌘S", .copyScreenshot: "⇧⌘C",
            .upload: nil, .print: "⌘P", .pin: nil, .addScreenshot: "⇧⌘I", .increaseToolSize: "=", .decreaseToolSize: "-", .backgroundTool: "B",
            .toolMove: "V", .toolCrop: "K", .toolDraw: "D", .toolHighlighter: "M", .toolLine: "L", .toolText: "T",
            .toolArrow: "A", .toolCounter: "C", .toolEllipse: "E", .toolRedaction: "P", .toolRectangle: "R",
            .toolFilledRectangle: "F", .toolSpotlight: "H",
        ]
        for (command, display) in expected {
            XCTAssertEqual(s.shortcut(for: command)?.displayString, display, command.title)
        }
        XCTAssertEqual(store(cloud: true).shortcut(for: .upload)?.displayString, "⌘U", "Upload only while cloud is on")
        XCTAssertEqual(s.shortcut(for: .toolFilledRectangle)?.displayString, "F")
    }

    func testAssigningAUsedShortcutClearsTheOtherCommand() {
        let s = store()
        s.set(LocalShortcut(key: "k"), for: .toolText)
        XCTAssertEqual(s.shortcut(for: .toolText), LocalShortcut(key: "k"))
        XCTAssertNil(s.shortcut(for: .toolCrop), "Crop gave up K")
        XCTAssertEqual(s.command(matching: keyEvent("k")), .toolText)
        s.set(nil, for: .toolText)
        XCTAssertNil(s.command(matching: keyEvent("k")))
    }

    func testRestoreDefaults() {
        let s = store()
        s.set(LocalShortcut(key: "s", modifiers: [.option, .command]), for: .save)
        s.set(nil, for: .toolArrow)
        s.restoreDefaults()
        XCTAssertEqual(s.shortcut(for: .save), EditorCommand.save.defaultShortcut)
        XCTAssertEqual(s.shortcut(for: .toolArrow), LocalShortcut(key: "a"))
        XCTAssertNil(defaults.object(forKey: LocalShortcutStore.defaultsKey))

        // Restore Defaults in the tab resets the global ones too.
        let globals = MemoryShortcutStore()
        globals.setShortcut(.init(.nine, modifiers: [.command]), for: .captureArea)
        globals.setShortcut(.init(.one, modifiers: [.command, .option]), for: .captureAreaSave)
        s.set(nil, for: .save)
        let settings = AppSettings(defaults: defaults)
        settings.claimedSystemShortcuts = [KeyboardShortcuts.Name.captureArea.rawValue]
        let recording = RecordingShortcutStore(defaults: defaults, isCloudAvailable: false)
        recording.set(LocalShortcut(key: "g"), for: .startVideo)
        let scrolling = ScrollingShortcutStore(defaults: defaults, isCloudAvailable: false)
        scrolling.set(LocalShortcut(key: "g"), for: .startStop)
        ShortcutDefaults.restoreAll(globals: globals, editor: s, recording: recording, scrolling: scrolling, settings: settings)
        XCTAssertEqual(recording.shortcut(for: .startVideo), LocalShortcut(key: "\r"))
        XCTAssertEqual(scrolling.shortcut(for: .startStop), LocalShortcut(key: "\r"))
        XCTAssertEqual(globals.shortcut(for: .captureArea), KeyboardShortcuts.Name.captureArea.initialShortcut)
        XCTAssertNil(globals.shortcut(for: .captureAreaSave))
        XCTAssertEqual(s.shortcut(for: .save), EditorCommand.save.defaultShortcut)
        XCTAssertEqual(settings.claimedSystemShortcuts, [], "the app holds no system key after a restore")
    }

    func testStorePersists() {
        let a = store()
        a.set(LocalShortcut(key: "s", modifiers: [.option, .command]), for: .save)
        a.set(nil, for: .toolMove)
        let b = store()
        XCTAssertEqual(b.shortcut(for: .save), LocalShortcut(key: "s", modifiers: [.option, .command]))
        XCTAssertNil(b.shortcut(for: .toolMove), "a cleared shortcut stays cleared")
        XCTAssertEqual(b.shortcut(for: .toolCrop), LocalShortcut(key: "k"), "untouched commands keep their default")
    }

    // MARK: Typing guard

    func testBareKeysAreIgnoredWhileEditingText() {
        let s = store()
        XCTAssertEqual(EditorShortcutRouter.command(for: keyEvent("k"), in: s, isTyping: false), .toolCrop)
        XCTAssertNil(EditorShortcutRouter.command(for: keyEvent("k"), in: s, isTyping: true), "the text gets the K")
        XCTAssertNil(EditorShortcutRouter.command(for: keyEvent("="), in: s, isTyping: true))
        s.set(LocalShortcut(key: "j", modifiers: .shift), for: .toolText)
        XCTAssertNil(EditorShortcutRouter.command(for: keyEvent("J", .shift), in: s, isTyping: true), "Shift-only is typed too")
        XCTAssertEqual(EditorShortcutRouter.command(for: keyEvent("J", .shift), in: s, isTyping: false), .toolText)
    }

    func testCommandShortcutsStillWorkWhileEditingText() {
        let s = store()
        XCTAssertEqual(EditorShortcutRouter.command(for: keyEvent("s", .command), in: s, isTyping: true), .save)
        XCTAssertNil(EditorShortcutRouter.command(for: keyEvent("c", .command), in: s, isTyping: true),
                     "⌘C copies the selected text")
        XCTAssertEqual(EditorShortcutRouter.command(for: keyEvent("c", .command), in: s, isTyping: false), .copyObject)
        XCTAssertEqual(EditorShortcutRouter.command(for: keyEvent("S", [.shift, .command]), in: s, isTyping: true), .saveAs)
    }

    // MARK: Recorder

    func testRecorderRefusesReservedCombinations() {
        for (key, modifiers) in [("q", NSEvent.ModifierFlags.command), ("w", .command), (",", .command), ("z", .command),
                                 ("Z", [.shift, .command])] {
            XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent(key, modifiers)), .refused, "\(modifiers) \(key)")
        }
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("k")), .set(LocalShortcut(key: "k")), "bare keys are allowed")
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("s", [.option, .command])),
                       .set(LocalShortcut(key: "s", modifiers: [.option, .command])))
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("\u{1b}", keyCode: 53)), .cancel)
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("\t", keyCode: 48)), .cancel, "Tab leaves the field")
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("\u{7f}", keyCode: 51)), .clear)
        for (key, code) in [(" ", UInt16(49)), ("\r", 36), ("\u{3}", 76)] {
            XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent(key, keyCode: code)), .refused, "bare \(code)")
            XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent(key, .shift, keyCode: code)), .refused, "⇧\(code)")
        }
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("\r", .command, keyCode: 36)),
                       .set(LocalShortcut(key: "\r", modifiers: .command)), "⌘↩ is fine")
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("\u{F700}", keyCode: 126)), .refused, "arrows stay the canvas's")
        XCTAssertEqual(LocalShortcutRecording.result(for: keyEvent("\u{F704}", .command, keyCode: 122)), .refused, "function keys")

        let field = LocalShortcutRecorderField()
        var changes: [LocalShortcut?] = []
        var refusals = 0
        field.onChange = { changes.append($0) }
        field.refuse = { refusals += 1 }
        field.handle(keyEvent("w", .command))
        XCTAssertEqual(changes.count, 0, "refused: nothing changes")
        XCTAssertEqual(refusals, 1)
        field.handle(keyEvent("x"))
        XCTAssertEqual(field.stringValue, "X")
        field.handle(keyEvent("\u{7f}", keyCode: 51))
        XCTAssertEqual(changes, [LocalShortcut(key: "x"), nil])
        XCTAssertEqual(field.stringValue, "")
        XCTAssertEqual(field.placeholderString, LocalShortcutRecorderField.recordTitle)
    }

    func testRecorderListensWhileFocusedAndClearsFromItsButton() throws {
        let field = LocalShortcutRecorderField()
        field.shortcut = LocalShortcut(key: "k")
        var changes: [LocalShortcut?] = []
        var paused: [Bool] = []
        field.onChange = { changes.append($0) }
        field.pauseGlobalShortcuts = { paused.append($0) }
        // An off-screen window, never ordered front.
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 200, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        defer { window.contentView = nil }
        field.frame = NSRect(origin: NSPoint(x: 10, y: 8), size: field.intrinsicContentSize)
        window.contentView?.addSubview(field)
        XCTAssertEqual(field.stringValue, "K")
        XCTAssertFalse(field.isRecording)
        func click(at local: NSPoint) throws {
            let point = field.convert(local, to: nil)
            field.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        let middle = NSPoint(x: 30, y: field.bounds.midY)

        // Focus alone (the window opening, Tab) does not start listening.
        window.makeFirstResponder(field)
        XCTAssertFalse(field.isRecording)
        XCTAssertFalse(window.firstResponder === field, "the field takes the keyboard only from a click")
        XCTAssertFalse(field.canBecomeKeyView)

        try click(at: middle)
        XCTAssertTrue(field.isRecording)
        XCTAssertTrue(window.firstResponder === field)
        XCTAssertEqual(field.placeholderString, LocalShortcutRecorderField.listeningTitle)
        XCTAssertEqual(field.stringValue, "", "empty while listening, so \"Press Shortcut\" shows over the set K")
        XCTAssertNil((field.cell as? NSSearchFieldCell)?.cancelButtonCell, "no clear button while listening")
        XCTAssertEqual(paused, [true], "global shortcuts are off while it listens")
        field.keyDown(with: keyEvent("\u{1b}", keyCode: 53))
        XCTAssertFalse(field.isRecording, "Esc stops listening")
        XCTAssertEqual(field.stringValue, "K", "and the shortcut shows again")
        XCTAssertFalse(window.firstResponder === field)
        XCTAssertEqual(changes.count, 0, "and changes nothing")
        XCTAssertEqual(paused, [true, false])

        try click(at: middle)
        XCTAssertTrue(field.performKeyEquivalent(with: keyEvent("s", [.option, .command])), "command keys reach it before the menus")
        XCTAssertEqual(changes, [LocalShortcut(key: "s", modifiers: [.option, .command])])
        XCTAssertFalse(field.isRecording)

        try click(at: middle)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(field.isRecording, "leaving the window stops listening")
        XCTAssertEqual(paused.last, false)

        let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
        let clear = cell.cancelButtonRect(forBounds: field.bounds)
        XCTAssertFalse(clear.isEmpty, "a set shortcut shows the clear button")
        try click(at: NSPoint(x: clear.midX, y: clear.midY))
        XCTAssertEqual(changes.last, .some(nil), "the clear button clears")
        XCTAssertEqual(field.stringValue, "")
        XCTAssertNil(cell.cancelButtonCell, "and goes away while empty")
    }

    // MARK: Catalogue

    func testCatalogueOmitsActionsWithoutAFeature() {
        for cloud in [false, true] {
            let titles = ShortcutCatalogue.groups(isCloudAvailable: cloud).flatMap(\.rows).map(\.title)
            XCTAssertTrue(titles.contains("Scrolling Capture"), "it exists now")
            XCTAssertEqual(titles.contains("Capture Area & Upload to Cloud"), cloud)
            XCTAssertEqual(titles.contains("Upload to Cloud"), cloud)
            XCTAssertTrue(titles.contains("Spotlight Tool"), "the Spotlight tool exists now")
            XCTAssertTrue(titles.contains("Background Tool"), "the Background panel exists now")
            XCTAssertTrue(titles.contains("Add New Screenshot"), "Add Screenshot exists now")
            XCTAssertTrue(titles.contains("Toggle Camera Fullscreen"), "the camera exists now")
            XCTAssertTrue(titles.contains("Start GIF Recording"), "GIFs exist now")
        }
        let groups = ShortcutCatalogue.groups.map(\.title)
        XCTAssertTrue(groups.contains("Screen Recording"), "recording exists now"); XCTAssertTrue(groups.contains("OCR"), "text recognition exists now")
    }

    func testCatalogueOrderMatchesTheChecklist() {
        let groups = ShortcutCatalogue.groups(isCloudAvailable: true)
        XCTAssertEqual(groups.map(\.title), ["General", "Screenshots", "Screen Recording", "Scrolling Capture", "OCR", "Quick Access Overlay", "Pin", "Annotate",
                                             "Annotate tools"])
        XCTAssertEqual(groups.map { $0.rows.map(\.title) }, [
            ["All-In-One", "Toggle Desktop Icons", "Open Capture History", "Restore Last Capture"],
            ["Capture Area", "Capture Previous Area", "Capture Fullscreen", "Capture Window", "Self-Timer", "Capture Area & Copy to Clipboard",
             "Capture Area & Save", "Capture Area & Upload to Cloud", "Capture Area & Annotate", "Capture Area & Pin to the Screen"],
            ["Record Screen / Stop Recording", "Select Window", "Start Video Recording", "Start GIF Recording", "Pause/Resume Recording", "Restart Recording",
             "Toggle Camera Fullscreen"],
            ["Scrolling Capture", "Start/Stop Capturing"],
            ["Capture Text", "Capture Text With Line Breaks", "Capture Text Without Line Breaks"],
            ["Hide/Show Overlays", "Save All Overlays", "Close All Overlays"],
            ["Choose and Pin an Image", "Toggle Pins Visibility", "Close All Pins", "Pin Last Screenshot"],
            ["Open File", "Open From Clipboard", "Annotate Last Screenshot", "Copy Object to Clipboard", "Duplicate Object", "Save",
             "Save as", "Copy Screenshot to Clipboard", "Upload to Cloud", "Print", "Pin to the Screen", "Add New Screenshot", "Add Screenshot From File"],
            ["Increase Tool Size", "Decrease Tool Size", "Background Tool", "Move Tool", "Crop Tool", "Draw Tool", "Highlighter Tool", "Line Tool",
             "Text Tool", "Arrow Tool", "Counter Tool", "Ellipse Tool", "Redaction Tool", "Spotlight Tool", "Rectangle Tool",
             "Filled Rectangle Tool"],
        ])
        XCTAssertEqual(Set(KeyboardShortcuts.Name.allNames.map(\.rawValue)).count, 32, "every global shortcut, once")
    }

    // MARK: Menus

    func testMainMenuFollowsTheStore() throws {
        let s = store()
        let menu = MainMenu.build(actions: FakeActions(isCloudAvailable: false), shortcuts: s)
        let file = try XCTUnwrap(menu.item(withTitle: "File")?.submenu)
        let save = try XCTUnwrap(file.item(withTitle: "Save"))
        XCTAssertEqual(save.keyEquivalent, "s"); XCTAssertEqual(save.keyEquivalentModifierMask, [.command])
        XCTAssertNotNil(file.item(withTitle: "Print…"))
        s.set(LocalShortcut(key: "s", modifiers: [.option, .command]), for: .save)
        XCTAssertEqual(save.keyEquivalent, "s"); XCTAssertEqual(save.keyEquivalentModifierMask, [.option, .command])
        s.set(LocalShortcut(key: "x"), for: .save)
        XCTAssertEqual(save.keyEquivalent, "", "a bare key is the canvas's, not the menu's")
        s.restoreDefaults()
        XCTAssertEqual(save.keyEquivalentModifierMask, [.command])
    }

    func testStatusMenuShowsTheNewGlobalShortcuts() {
        let names = StatusMenuLayout.entries.flatMap { entry -> [KeyboardShortcuts.Name] in
            switch entry {
            case .item(let item): return item.shortcut.map { [$0] } ?? []
            case .submenu(_, _, let children):
                return children.compactMap { if case .item(let item) = $0 { return item.shortcut } else { return nil } }
            case .separator, .recentUploads: return []
            }
        }
        for name in [KeyboardShortcuts.Name.restoreLastCapture, .closeAllOverlays, .togglePins, .closeAllPins,
                     .annotateOpenFile, .pinImageFromFile] {
            XCTAssertTrue(names.contains(name), name.rawValue)
        }
    }

    // MARK: Global actions

    func testAnActionShortcutLeavesTheAfterCaptureActionsOutUnlessAskedToRunThem() {
        let suite = "ShortcutsTests.\(UUID().uuidString)", settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        XCTAssertEqual(CaptureDisposition.shortcut(.copy, settings: settings), .only(.copy))
        settings.ignoreAfterCaptureInActionShortcuts = false
        XCTAssertEqual(CaptureDisposition.shortcut(.copy, settings: settings), .also(.copy))
    }

    func testCaptureAreaAndSaveUsesOnlyDisposition() {
        XCTAssertEqual(KeyboardShortcuts.Name.captureAreaCopy.areaAction, .copy)
        XCTAssertEqual(KeyboardShortcuts.Name.captureAreaSave.areaAction, .save)
        XCTAssertEqual(KeyboardShortcuts.Name.captureAreaUpload.areaAction, .upload)
        XCTAssertEqual(KeyboardShortcuts.Name.captureAreaAnnotate.areaAction, .annotate)
        XCTAssertEqual(KeyboardShortcuts.Name.captureAreaPin.areaAction, .pin)
        XCTAssertNil(KeyboardShortcuts.Name.captureArea.areaAction)
        for name in [KeyboardShortcuts.Name.captureAreaCopy, .captureAreaSave, .captureAreaAnnotate, .captureAreaPin] {
            XCTAssertTrue(KeyboardShortcuts.Name.captureNames.contains(name), "\(name.rawValue) gets a Control variant")
        }
    }

    func testEveryOtherGlobalShortcutHasAnAction() {
        let env = AppEnvironment(settings: AppSettings(defaults: defaults), permission: FakePermission())
        let wired = Set(env.otherShortcutActions().map(\.0.rawValue))
        let captures = Set(KeyboardShortcuts.Name.captureNames.map(\.rawValue))
        XCTAssertEqual(wired.union(captures), Set(KeyboardShortcuts.Name.allNames.map(\.rawValue)))
    }

    func testLastScreenshotActionsBeepWhenThereIsNone() throws {
        let env = AppEnvironment(settings: AppSettings(defaults: defaults), permission: FakePermission())
        var beeps = 0
        env.beep = { beeps += 1 }
        let pasteboard = makeTestPasteboard()
        defer { pasteboard.releaseGlobally() }
        env.pasteboard = pasteboard
        env.pinLastScreenshot()
        XCTAssertEqual(beeps, 1)
        XCTAssertTrue(env.pins.panels.isEmpty, "nothing pinned")
        env.annotateLastScreenshot()
        XCTAssertEqual(beeps, 2)
        XCTAssertNil(env.openEditor(for: UUID()))
        env.annotateFromClipboard()
        XCTAssertEqual(beeps, 3, "no image on the clipboard")

        // A capture whose file is gone does not count; one that exists does.
        let tmp = try makeTempFolder("ShortcutsTests")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("a.png")
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: file)
        let kept = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area,
                           screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        let gone = Capture(id: UUID(), fileURL: tmp.appendingPathComponent("gone.png"), pixelSize: CGSize(width: 20, height: 10),
                           scale: 1, kind: .area, screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        env.recordCapture(kept)
        env.recordCapture(gone)
        XCTAssertEqual(env.lastScreenshot()?.id, kept.id)
        env.pinLastScreenshot()
        XCTAssertEqual(beeps, 3)
        XCTAssertEqual(env.pins.panels.map(\.capture.id), [kept.id])
        env.pins.closeAll()
    }

    func testOpenFromClipboardImportsTheImage() throws {
        let tmp = try makeTempFolder("ShortcutsTests")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let pasteboard = makeTestPasteboard()
        defer { pasteboard.releaseGlobally() }
        let image = NSImage(cgImage: makeTestImage(width: 40, height: 20), size: NSSize(width: 20, height: 10))
        pasteboard.clearContents()
        pasteboard.writeObjects([image])
        let capture = try XCTUnwrap(try ImageImporter.importImage(from: pasteboard, into: CaptureStore(root: tmp), displayID: 1))
        XCTAssertEqual(capture.kind, .imported)
        XCTAssertEqual(capture.pixelSize, CGSize(width: 40, height: 20))
        XCTAssertEqual(capture.scale, 2, "pixels over points")
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.fileURL.path))
        pasteboard.clearContents()
        XCTAssertNil(try ImageImporter.importImage(from: pasteboard, into: CaptureStore(root: tmp), displayID: 1))
    }

    // MARK: Editor

    private func editorController(_ s: LocalShortcutStore) throws -> (EditorWindowController, URL) {
        let tmp = try makeTempFolder("ShortcutsTests")
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 200, height: 100), scale: 1, to: file)
        let capture = Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 200, height: 100), scale: 1, kind: .area,
                              screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
        return (try EditorWindowController(capture: capture, registry: EditorRegistry(), host: nil, shortcuts: s), tmp)
    }

    func testEditorRunsShortcutsFromTheStore() throws {
        let s = store()
        let (controller, tmp) = try editorController(s)
        defer { controller.close(); try? FileManager.default.removeItem(at: tmp) }
        XCTAssertTrue(controller.handleShortcut(keyEvent("k")))
        XCTAssertEqual(controller.editor.tool(), .crop)
        XCTAssertTrue(controller.handleShortcut(keyEvent("e")))
        XCTAssertEqual(controller.editor.tool(), .ellipse)
        XCTAssertEqual(controller.toolTip(for: .ellipse), "Ellipse (E)")
        s.set(LocalShortcut(key: "o"), for: .toolEllipse)
        XCTAssertEqual(controller.toolTip(for: .ellipse), "Ellipse (O)", "tooltips follow the store")
        XCTAssertFalse(controller.handleShortcut(keyEvent("e")), "E is free now")
        XCTAssertTrue(controller.handleShortcut(keyEvent("=")))
        XCTAssertEqual(controller.editor.style().strokeWidth, 10, "= steps the size up")
        XCTAssertTrue(controller.handleShortcut(keyEvent("-")))
        XCTAssertTrue(controller.handleShortcut(keyEvent("-")))
        XCTAssertTrue(controller.handleShortcut(keyEvent("-")))
        XCTAssertTrue(controller.handleShortcut(keyEvent("-")))
        XCTAssertEqual(controller.editor.style().strokeWidth, 1, "and clamps at the smallest")
    }

    func testCopyObjectAndPasteAnAnnotation() throws {
        let s = store()
        let (controller, tmp) = try editorController(s)
        defer { controller.close(); try? FileManager.default.removeItem(at: tmp) }
        let pasteboard = makeTestPasteboard()
        defer { pasteboard.releaseGlobally() }
        controller.pasteboard = pasteboard
        let editor = controller.editor
        let none = Modifiers(shift: false, option: false, command: false)
        _ = editor.setTool(tool: .rectangle)
        _ = editor.pointerDown(p: FfiPoint(x: 20, y: 20), m: none, zoom: 1, clickCount: 1)
        _ = editor.pointerUp(p: FfiPoint(x: 80, y: 60), m: none, zoom: 1)
        if editor.selection() == nil {
            _ = editor.setTool(tool: .select)
            _ = editor.pointerDown(p: FfiPoint(x: 20, y: 40), m: none, zoom: 1, clickCount: 1)
            _ = editor.pointerUp(p: FfiPoint(x: 20, y: 40), m: none, zoom: 1)
        }
        XCTAssertNotNil(editor.selection(), "the rectangle is selected")
        func annotationCount() -> Int {
            let doc = try? JSONSerialization.jsonObject(with: Data(editor.documentJson().utf8)) as? [String: Any]
            return (doc?["annotations"] as? [Any])?.count ?? 0
        }
        XCTAssertEqual(annotationCount(), 1)
        XCTAssertTrue(controller.handleShortcut(keyEvent("c", .command)))
        XCTAssertNotNil(pasteboard.string(forType: EditorWindowController.annotationType))
        controller.paste(nil)
        XCTAssertEqual(annotationCount(), 2, "pasted as a second annotation")
        XCTAssertTrue(controller.perform(.duplicateObject))
        XCTAssertEqual(annotationCount(), 3)
    }

    func testPrintSendsTheFlattenedImage() throws {
        let (controller, tmp) = try editorController(store())
        defer { controller.close(); try? FileManager.default.removeItem(at: tmp) }
        let printed = expectation(description: "print")
        controller.runPrint = { operation in
            XCTAssertNotNil(operation.view)
            printed.fulfill()
        }
        XCTAssertTrue(controller.handleShortcut(keyEvent("p", .command)))
        wait(for: [printed], timeout: 5)
    }

    /// A press beside the words of a plate begins listening too.
    @MainActor
    func testAPressOnThePlateBeginsRecording() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 60), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = LocalShortcutRecorderField()
        var isSet = false
        let plate = RecorderPlate(field: field) { isSet }
        window.contentView?.addSubview(plate)
        XCTAssertEqual(field.placeholderAttributedString?.string, "Record shortcut")
        let press = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        plate.mouseDown(with: press)
        XCTAssertTrue(field.isRecording)
        window.makeFirstResponder(nil)
        XCTAssertFalse(field.isRecording)
        isSet = true
        plate.refresh()
        XCTAssertEqual(field.textColor, .white)

        // The x shows under the pointer alone.
        field.shortcut = LocalShortcut(key: "k", modifiers: .command)
        plate.refresh()
        let clear = try XCTUnwrap((field.cell as? NSSearchFieldCell)?.cancelButtonCell)
        XCTAssertTrue(clear.isTransparent)
        plate.mouseEntered(with: press)
        XCTAssertFalse(clear.isTransparent)
        plate.mouseExited(with: press)
        XCTAssertTrue(clear.isTransparent)
    }

    /// The list is lazy: a row it knows by a name twice would be drawn once.
    @MainActor
    func testNoGroupHasTwoRowsOfOneName() {
        let titles = ShortcutCatalogue.groups(isCloudAvailable: true).flatMap { $0.rows.map(\.title) }
        XCTAssertEqual(titles.count, Set(titles).count)
    }
}
