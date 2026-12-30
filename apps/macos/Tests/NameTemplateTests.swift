import AppKit
import SwiftUI
import XCTest
@testable import NotBoringScreenshot

/// Answers when told to, as a person would.
@MainActor
final class FakeNamePrompt: NamePrompting {
    private(set) var asked: [(id: UUID, suggested: String)] = []
    private var answer: ((NameAnswer) -> Void)?
    /// What is typed when something else ends the question.
    var typed: String?
    func ask(_ capture: Capture, suggested: String, answer: @escaping (NameAnswer) -> Void) {
        asked.append((capture.id, suggested))
        self.answer = answer
    }
    func isAsking(for id: UUID) -> Bool { answer != nil && asked.last?.id == id }
    func finish(_ id: UUID?, isSaving: Bool) {
        guard answer != nil, id == nil || id == asked.last?.id else { return }
        reply(NameAnswer(name: typed, isBeingSaved: isSaving))
    }
    func cancel(_ id: UUID) { if isAsking(for: id) { answer = nil } }
    func reply(_ value: NameAnswer) {
        let answer = answer
        self.answer = nil
        answer?(value)
    }
}

final class NameTemplateTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    /// 2026-01-05 07:03:09 UTC.
    private let date = Date(timeIntervalSince1970: 1_767_596_589)

    private func name(_ pattern: String, kind: CaptureKind = .area, counter: Int = 12) -> String {
        NameTemplate(pattern: pattern).name(date: date, kind: kind, counter: counter, timeZone: utc)
    }

    func testStandardTemplateMatchesTodaysNames() {
        XCTAssertEqual(name(NameTemplate.standard.pattern), "Screenshot 2026-01-05 at 07.03.09")
        XCTAssertEqual(name(NameTemplate.standard.pattern, kind: .imported), "Screenshot 2026-01-05 at 07.03.09")
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc, scale: 2, retinaSuffix: true, format: .jpeg),
                       "Screenshot 2026-01-05 at 07.03.09@2x.jpg")
    }

    func testEveryTokenExpands() {
        let expected = ["{year}": "2026", "{month}": "01", "{day}": "05", "{hour}": "07", "{minute}": "03", "{second}": "09",
                        "{monthName}": "January", "{weekday}": "Monday", "{window}": "Inbox", "{app}": "Mail", "{ampm}": "AM", "{random}": "x7k2",
                        "{kind}": "Screenshot", "{counter}": "12"]
        XCTAssertEqual(Set(NameTemplate.Token.allCases.map(\.text)), Set(expected.keys))
        XCTAssertEqual(Set(NameTemplate.Token.allCases.map(\.symbol)).count, expected.count, "each chip has its own letter")
        let source = CaptureSource(appName: "Mail", windowTitle: "Inbox")
        for (token, value) in expected {
            let made = NameTemplate(pattern: "a \(token) b \(token)").name(date: date, kind: .area, counter: 12, timeZone: utc, source: source,
                                                                           random: { "x7k2" })
            XCTAssertEqual(made, "a \(value) b \(value)", token)
        }
        for kind in [CaptureKind.window, .fullscreen] { XCTAssertEqual(name("{kind}", kind: kind), "Screenshot") }
        XCTAssertEqual(name("{kind}", kind: .imported), "Image")
    }

    func testTheHourGoesToTwelveBesideAmPm() {
        func hour(_ hour: Int) -> String {
            NameTemplate(pattern: "{hour} {ampm}").name(date: Date(timeIntervalSince1970: TimeInterval(hour * 3600)), kind: .area, counter: 1, timeZone: utc)
        }
        XCTAssertEqual([0, 9, 12, 23].map(hour), ["12 AM", "09 AM", "12 PM", "11 PM"])
    }

    func testAWindowsTitleIsNeverReadAsAPattern() {
        let source = CaptureSource(appName: "Notes", windowTitle: "{app} {day}")
        XCTAssertEqual(NameTemplate(pattern: "{window}").name(date: date, kind: .area, counter: 1, timeZone: utc, source: source), "{app} {day}")
        XCTAssertEqual(name("{app}{window}"), "Screenshot 2026-01-05 at 07.03.09", "nothing known, nothing left")
    }

    func testIllegalCharactersAreRemovedWhenAsked() {
        let source = CaptureSource(windowTitle: #"a/b\c:d*e?f"g<h>i|j"#)
        func made(_ removes: Bool) -> String {
            NameTemplate(pattern: "{window}").name(date: date, kind: .area, counter: 1, timeZone: utc, source: source, removesIllegal: removes)
        }
        XCTAssertEqual(made(true), "abcdefghij")
        XCTAssertEqual(made(false), #"a-b\c-d*e?f"g<h>i|j"#, "still what macOS takes")
    }

    func testRandomCharacters() {
        let some = (0..<20).map { _ in NameTemplate.randomCharacters() }
        XCTAssertTrue(some.allSatisfy { $0.count == 4 && $0.allSatisfy { $0.isLetter || $0.isNumber } })
        XCTAssertGreaterThan(Set(some).count, 15)
    }

    func testTheWindowInFrontIsNeverOurs() {
        func window(_ pid: Int32, _ layer: Int, _ app: String, _ title: String?) -> [String: Any] {
            var entry: [String: Any] = [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowOwnerName as String: app]
            entry[kCGWindowName as String] = title
            return entry
        }
        let list = [window(5, 25, "Menu", nil), window(7, 0, "Ours", "Card"), window(9, 0, "Mail", "Inbox"), window(3, 0, "Notes", "Later")]
        XCTAssertEqual(CaptureSource.front(in: list, ownProcess: 7), CaptureSource(appName: "Mail", windowTitle: "Inbox"))
        XCTAssertNil(CaptureSource.front(in: Array(list.prefix(2)), ownProcess: 7))
        XCTAssertEqual(CaptureSource.front(in: [window(9, 0, "Mail", nil)], ownProcess: 7)?.windowTitle, "", "a title macOS keeps back")
    }

    func testIllegalCharactersAreReplaced() {
        XCTAssertEqual(name("a/b:c"), "a-b-c")
        XCTAssertEqual(name("a\nb\u{0}c\u{2028}d"), "a-b-c-d")
        XCTAssertEqual(name(".hidden"), "-hidden", "a dot first would hide the file")
        XCTAssertEqual(name(".."), "--")
        XCTAssertEqual(name("  v1.2  "), "v1.2")
        XCTAssertLessThanOrEqual(name(String(repeating: "é", count: 400)).utf8.count, 200)
        XCTAssertEqual(name("設計 {day}"), "設計 05")
    }

    func testEmptyResultFallsBackToStandard() {
        for pattern in ["", "   ", "\n"] { XCTAssertEqual(name(pattern), "Screenshot 2026-01-05 at 07.03.09") }
    }

    func testUnknownTokensAreKept() {
        XCTAssertEqual(name("{nope} {day} {Day} {"), "{nope} 05 {Day} {")
    }

    func testTypedNamesLoseOnlyAnImageExtension() {
        XCTAssertEqual(NameTemplate.fileName(typed: " invoice.PNG "), "invoice")
        XCTAssertEqual(NameTemplate.fileName(typed: "report v1.2"), "report v1.2")
        XCTAssertNil(NameTemplate.fileName(typed: "  "))
    }
}

/// Names from the setting to the saved file.
@MainActor
final class CaptureNamingTests: XCTestCase {
    private var tmp: URL!
    private var exports: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var presenter: FakePresenter!
    private var prompt: FakeNamePrompt!
    private var pasteboard: NSPasteboard!
    private var actions: CaptureActions!
    private var coordinator: CaptureCoordinator!

    override func setUp() async throws {
        tmp = try makeTempFolder("CaptureNamingTests")
        exports = tmp.appendingPathComponent("Exports")
        try FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        suiteName = "CaptureNamingTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = exports
        settings.retinaSuffix = false
        presenter = FakePresenter()
        prompt = FakeNamePrompt()
        pasteboard = makeTestPasteboard()
        actions = CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel())
        actions.names.prompt = prompt
        let permission = FakePermission(); permission.isGranted = true
        coordinator = CaptureCoordinator(
            capturer: FakeCapturer(), permission: permission, permissionUI: FakePermissionUI(), selection: FakeSelection(), presenter: presenter,
            errors: FakeErrors(), store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings, actions: actions,
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) }, isControlDown: { false },
            displays: FakeDisplays(), sound: FakeSound(), namePrompt: prompt)
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: exports.path)) ?? []).sorted() }

    func testCounterIncrementsAndPersists() async throws {
        settings.nameTemplate = "shot {counter}"
        settings.saveAfterCapture = true
        await coordinator.start(.fullscreen)
        await coordinator.start(.fullscreen, disposition: .only(.copy))
        await coordinator.start(.fullscreen)
        XCTAssertEqual(saved, ["shot 1.png", "shot 3.png"], "one per capture, saved or not")
        let first = presenter.presented[0]
        XCTAssertEqual(actions.exportName(for: first), "shot 1.png")
        XCTAssertEqual(actions.suggestedName(for: first), "shot 1.png", "asking again does not count")
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).nameCounter, 4)
    }

    func testExistingFileGetsAUniqueName() async throws {
        settings.nameTemplate = "same"
        settings.saveAfterCapture = true
        for _ in 0..<3 { await coordinator.start(.fullscreen) }
        XCTAssertEqual(saved, ["same 2.png", "same 3.png", "same.png"])
    }

    func testAskForNameUsesTheEnteredName() async throws {
        settings.askForNameAfterCapture = true
        settings.saveAfterCapture = true
        var renamed: [String] = []
        actions.names.onRename = { renamed.append($1) }
        await coordinator.start(.fullscreen)
        XCTAssertEqual(saved, [], "Save waits for the name")
        prompt.reply(NameAnswer(name: "invoice"))
        XCTAssertEqual(saved, ["invoice.png"])
        XCTAssertEqual(renamed, ["invoice"])
        XCTAssertEqual(actions.exportName(for: presenter.presented[0]), "invoice.png", "and for dragging")
    }

    func testEscKeepsTheTemplateName() async throws {
        settings.nameTemplate = "shot {counter}"
        settings.askForNameAfterCapture = true
        settings.saveAfterCapture = true
        await coordinator.start(.fullscreen)
        XCTAssertEqual(prompt.asked.map(\.suggested), ["shot 1"])
        prompt.reply(NameAnswer())
        XCTAssertEqual(saved, ["shot 1.png"])
    }

    func testNamePromptDoesNotBlockTheThumbnail() async throws {
        settings.askForNameAfterCapture = true
        settings.copyAfterCapture = true
        presenter.onPresent = { [unowned self] _ in XCTAssertEqual(prompt.asked.count, 0, "shown first") }
        await coordinator.start(.fullscreen)
        XCTAssertEqual(presenter.presented.count, 1)
        XCTAssertEqual(prompt.asked.count, 1)
        XCTAssertNotNil(pasteboard.data(forType: .png), "copied without waiting")
        XCTAssertTrue(prompt.isAsking(for: presenter.presented[0].id))
    }

    func testNothingAsksForACopyOrWhenOff() async throws {
        await coordinator.start(.fullscreen)
        settings.askForNameAfterCapture = true
        await coordinator.start(.fullscreen, disposition: .only(.copy))
        XCTAssertEqual(prompt.asked.count, 0)
    }

    func testTheNextCaptureTakesWhatIsTyped() async throws {
        settings.askForNameAfterCapture = true
        settings.saveAfterCapture = true
        prompt.typed = "first"
        await coordinator.start(.fullscreen)
        await coordinator.start(.fullscreen)
        XCTAssertEqual(saved, ["first.png"])
        XCTAssertEqual(prompt.asked.count, 2)
    }

    /// Save on the card while the question is open: one file, under what is typed.
    func testSavingWhileAskedWritesOneFile() async throws {
        settings.askForNameAfterCapture = true
        settings.saveAfterCapture = true
        prompt.typed = "typed"
        await coordinator.start(.fullscreen)
        XCTAssertEqual(try actions.save(presenter.presented[0])?.lastPathComponent, "typed.png")
        XCTAssertEqual(saved, ["typed.png"])
        // A drag is not a save: the after-capture Save still happens.
        await coordinator.start(.fullscreen)
        prompt.typed = "dragged"
        XCTAssertEqual(actions.exportName(for: presenter.presented[1]), "dragged.png")
        XCTAssertEqual(saved, ["dragged.png", "typed.png"])
    }
}

/// The panel, and the name in the rest of the app.
@MainActor
final class NamePromptTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var env: AppEnvironment!

    override func setUp() async throws {
        tmp = try makeTempFolder("NamePromptTests")
        suiteName = "NamePromptTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        settings.nameTemplate = "shot {counter}"
        env = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"),
                             captureRoot: tmp.appendingPathComponent("Captures"))
        _ = env.namePrompt
    }

    override func tearDown() async throws {
        env.closeAllOverlays()
        env = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture() throws -> Capture {
        let id = UUID(), url = env.store.newFileURL(id: id)
        try ImageFileWriter.writePNG(makeTestImage(), scale: 1, to: url)
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: 20, height: 10), scale: 1, kind: .area, screenRect: nil,
                       displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    private func ask(_ c: Capture) -> NamePromptPanel {
        env.namePrompt.ask(c, suggested: env.actions.names.name(for: c)) { [unowned self] in
            answers.append($0)
            if let name = $0.name { env.actions.names.rename(c.id, to: name) }
        }
        return env.namePrompt.panel!
    }
    private var answers: [NameAnswer] = []

    func testThePanelIsPrefilledAndSelected() throws {
        let panel = ask(try capture())
        XCTAssertEqual(panel.field.stringValue, "shot 1")
        XCTAssertEqual(panel.field.currentEditor()?.selectedRange, NSRange(location: 0, length: 6))
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.allowsToolTipsWhenApplicationIsInactive)
    }

    func testReturnTakesTheNameAndEscKeepsTheOld() throws {
        for (key, expected) in [(#selector(NSResponder.insertNewline(_:)), "a-b"), (#selector(NSResponder.cancelOperation(_:)), nil)] {
            let panel = ask(try capture())
            panel.field.currentEditor()?.string = "a/b.png"
            let editor = try XCTUnwrap(panel.field.currentEditor() as? NSTextView)
            XCTAssertTrue(panel.control(panel.field, textView: editor, doCommandBy: key))
            XCTAssertEqual(answers.last, NameAnswer(name: expected))
            XCTAssertNil(env.namePrompt.panel)
        }
        XCTAssertEqual(answers.count, 2, "each once")
    }

    func testNoCaptureShowsThePanel() throws {
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(ask(try capture())))
    }

    func testItSitsBesideTheCardAndOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 860), size = CGSize(width: 360, height: 70)
        let card = CGRect(x: 20, y: 182, width: 240, height: 150)
        XCTAssertEqual(OverlayLayout.promptFrame(size: size, beside: card, visibleFrame: screen, side: .left).origin, CGPoint(x: card.maxX + OverlayLayout.spacing, y: 182))
        let right = card.offsetBy(dx: 1160, dy: 0)
        XCTAssertEqual(OverlayLayout.promptFrame(size: size, beside: right, visibleFrame: screen, side: .right).maxX, right.minX - OverlayLayout.spacing)
        XCTAssertEqual(OverlayLayout.promptFrame(size: size, beside: nil, visibleFrame: screen, side: .right).maxX, 1440 - OverlayLayout.margin)
        let far = OverlayLayout.promptFrame(size: size, beside: CGRect(x: 1300, y: 850, width: 240, height: 150), visibleFrame: screen, side: .left)
        XCTAssertTrue(screen.contains(far))
    }

    func testClosingACardTakesTheNameAndDeletingDropsIt() throws {
        let closed = try capture()
        env.present(closed)
        ask(closed).field.stringValue = "kept"
        env.quickAccess.close(id: closed.id)
        XCTAssertEqual(answers, [NameAnswer(name: "kept")])
        let deleted = try capture()
        env.present(deleted)
        _ = ask(deleted)
        let item = try XCTUnwrap(env.quickAccess.thumbnailMenu(deleted.id).item(withTitle: "Delete"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(env.namePrompt.panel)
    }

    /// A card does not close itself while its name is being typed.
    func testAutoCloseWaitsForTheName() throws {
        settings.autoCloseEnabled = true
        settings.autoCloseAction = .close
        var pending: [@MainActor () -> Void] = []
        env.quickAccess.schedule = { _, work in pending.append(work); return {} }
        let c = try capture()
        env.present(c)
        let panel = ask(c)
        pending.removeFirst()()
        XCTAssertTrue(env.quickAccess.isShowing(id: c.id))
        panel.onDone?()
        XCTAssertEqual(pending.count, 1, "it starts again")
        pending.removeFirst()()
        XCTAssertFalse(env.quickAccess.isShowing(id: c.id))
    }

    func testQuittingTakesTheName() throws {
        ask(try capture()).field.stringValue = "last"
        env.finishBeforeQuitting()
        XCTAssertEqual(answers, [NameAnswer(name: "last")])
    }

    func testHistoryKeepsTheChosenName() throws {
        let c = try capture()
        env.recordCapture(c)
        XCTAssertEqual(env.history.entries.first?.name, "shot 1")
        ask(c).field.stringValue = "invoice"
        env.finishBeforeQuitting()
        XCTAssertEqual(env.history.entries.first?.name, "invoice")
        env.editorDidFlatten(c)
        XCTAssertEqual(env.history.entries.first?.name, "invoice", "an edit keeps it")
        // After a relaunch, a save from the history has it too.
        let later = AppEnvironment(settings: settings, permission: FakePermission(), historyRoot: tmp.appendingPathComponent("History"),
                                   captureRoot: tmp.appendingPathComponent("Later"))
        later.perform(.save, on: try XCTUnwrap(later.history.entries.first))
        XCTAssertEqual(later.history.entries.first?.savedURL?.lastPathComponent, "invoice.png")
    }

    // MARK: The Edit… sheet

    func testTokensGoInAtTheCaret() throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 60), styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let field = PatternTextView(frame: .zero)
        field.pattern = "ab"
        field.frame = CGRect(x: 0, y: 0, width: 200, height: 24)
        window.contentView?.addSubview(field)
        let insertion = TokenInsertion()
        insertion.field = field
        insertion.insert("{day}")
        XCTAssertEqual(field.pattern, "ab{day}", "at the end while the field is not in use")
        XCTAssertEqual(field.attributedString().length, 3, "a chip is one character")
        field.selectedRange = NSRange(location: 1, length: 1)
        insertion.insert("{year}")
        XCTAssertEqual(field.pattern, "a{year}{day}", "over the selection")
        XCTAssertEqual(field.selectedRange(), NSRange(location: 2, length: 0), "the caret is behind it")
        insertion.insert("{year}")
        insertion.insert("no\n{nope}")
        XCTAssertEqual(field.pattern, "a{year}{year}no {nope}{day}", "one line, and only what is known becomes a chip")
    }

    func testChipsLeaveThePatternAsText() {
        let field = PatternTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        for pattern in ["", "{day}", "{day}{day}", "a {app} – {window}!", NameTemplate.standard.pattern] {
            field.pattern = pattern
            XCTAssertEqual(field.pattern, pattern)
        }
        field.pattern = "a {app}"
        field.selectAll(nil)
        let board = NSPasteboard(name: .init("NameTemplateTests"))
        defer { board.releaseGlobally() }
        board.declareTypes([.string], owner: nil)
        XCTAssertTrue(field.writeSelection(to: board, type: .string))
        XCTAssertEqual(board.string(forType: .string), "a {app}")
    }

    func testTheSheetsExampleAndSave() {
        settings.nameCounter = 7
        settings.fileFormat = .jpeg
        XCTAssertEqual(NameTemplateSheet.example("a/{counter}", settings: settings, date: Date(), scale: 2), "a7@2x.jpg")
        XCTAssertEqual(settings.nameCounter, 7, "an example does not count")
        NameTemplateSheet.save("  ", to: settings)
        XCTAssertEqual(settings.nameTemplate, NameTemplate.standard.pattern)
        NameTemplateSheet.save("{kind} {counter}", to: settings)
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).nameTemplate, "{kind} {counter}")
    }

    /// Renders the panel and the sheet to PNGs. Skipped unless `NBS_SNAPSHOT_DIR` is set.
    func testRenderThePromptAndTheSheet() throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        settings.nameTemplate = "{kind} {year}-{month}-{day} no. {counter}"
        func write(_ view: NSView, _ name: String) throws {
            view.layoutSubtreeIfNeeded()
            let rep = try ScreenPhoto.picture(of: view)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path).appendingPathComponent(name))
        }
        for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let panel = NamePromptPanel(name: "Screenshot 2026-12-22 at 10.30.15")
            panel.appearance = NSAppearance(named: appearance)
            panel.selectName()
            try write(try XCTUnwrap(panel.contentView), "name-prompt-\(suffix).png")
            let host = NSHostingView(rootView: NameTemplateSheet(settings: settings).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize), styleMask: .titled, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = host
            try write(host, "name-sheet-\(suffix).png")
        }
    }
}
