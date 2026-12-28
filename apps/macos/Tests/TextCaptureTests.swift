import AppKit
import CoreImage
import XCTest
@testable import NotBoringScreenshot

final class FakeRecognizer: TextRecognizing, @unchecked Sendable {
    var text = ""
    var error: Error?
    private(set) var options: [RecognitionOptions] = []
    private(set) var ranOnMain: Bool?
    /// Held until `release`, so a test can overlap two recognitions.
    var holds = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    @MainActor func recognize(_ image: CGImage, _ options: RecognitionOptions) async throws -> String {
        self.options.append(options)
        let answer = text
        if holds { await withCheckedContinuation { waiting.append($0) } }
        if let error { throw error }
        return answer
    }

    @MainActor var isWaiting: Int { waiting.count }
    @MainActor func releaseLast() { waiting.removeLast().resume() }
}

private extension TextNotice {
    var link: URL? {
        if case .copied(_, let link) = self { return link }
        return nil
    }
}

@MainActor
final class FakeNotice: TextNoticePresenting {
    private(set) var shown: [TextNotice] = []
    func show(_ notice: TextNotice) { shown.append(notice) }
}

/// The recognised lines put together as text.
final class TextAssemblyTests: XCTestCase {
    /// A line whose top is `top` line heights down the picture.
    private func line(_ text: String, x: CGFloat = 0.1, top: CGFloat) -> (text: String, box: CGRect) {
        (text, CGRect(x: x, y: 1 - (top + 1) * 0.05, width: 0.3, height: 0.05))
    }

    func testAssemblyKeepsLineBreaks() {
        let lines = [line("First line", top: 0), line("second line", top: 1.3), line("After a gap", top: 4)]
        XCTAssertEqual(TextAssembly.assemble(lines: lines, keepLineBreaks: true), "First line\nsecond line\n\nAfter a gap")
    }

    func testAssemblyJoinsLinesAndRejoinsHyphenation() {
        func join(_ a: String, _ b: String) -> String {
            TextAssembly.assemble(lines: [line(a, top: 0), line(b, top: 1.2)], keepLineBreaks: false)
        }
        XCTAssertEqual(join("An exam-", "ple text"), "An example text")
        XCTAssertEqual(join("one", "two"), "one two")
        XCTAssertEqual(join("From Paris-", "Orly"), "From Paris- Orly", "a capital does not continue a word")
        XCTAssertEqual(join("pages 3 -", "five"), "pages 3 - five", "a dash on its own is a dash")
        XCTAssertEqual(TextAssembly.assemble(lines: [line("exam-", top: 0), line("ple", top: 1.2)], keepLineBreaks: true), "exam-\nple")
    }

    func testAssemblyOrdersByPosition() {
        // The right half of the first row sits a little higher than the left.
        let lines = [line("three", top: 2), line("two", x: 0.6, top: 0), line("one", top: 0.2)]
        XCTAssertEqual(TextAssembly.assemble(lines: lines, keepLineBreaks: true), "one two\nthree")
        XCTAssertEqual(TextAssembly.assemble(lines: lines.reversed(), keepLineBreaks: false), "one two three")
    }

    func testBlankPiecesGiveNothing() {
        XCTAssertEqual(TextAssembly.assemble(lines: [], keepLineBreaks: true), "")
        XCTAssertEqual(TextAssembly.assemble(lines: [line("  ", top: 0), line("", top: 1)], keepLineBreaks: true), "")
    }
}

/// Capture Text from the shortcut to the clipboard, with fakes at the edges.
@MainActor
final class TextCaptureTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var capturer: FakeCapturer!
    private var selection: FakeSelection!
    private var presenter: FakePresenter!
    private var errors: FakeErrors!
    private var pasteboard: NSPasteboard!
    private var recognizer: FakeRecognizer!
    private var notice: FakeNotice!
    private var textCapture: TextCapture!
    private var coordinator: CaptureCoordinator!
    private var recorded: [Capture] = []
    private var running: Task<Void, Never>?

    override func setUp() async throws {
        tmp = try makeTempFolder("TextCaptureTests")
        suiteName = "TextCaptureTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = tmp
        // Every after-capture action that works, so any use of them shows.
        settings.copyAfterCapture = true; settings.saveAfterCapture = true
        capturer = FakeCapturer()
        selection = FakeSelection()
        selection.result = .area(rect: CGRect(x: 10, y: 10, width: 100, height: 50), displayID: 1,
                                 screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        presenter = FakePresenter()
        errors = FakeErrors()
        pasteboard = makeTestPasteboard()
        pasteboard.clearContents()
        pasteboard.setString("before", forType: .string)
        recognizer = FakeRecognizer()
        notice = FakeNotice()
        textCapture = TextCapture(settings: settings, recognizer: recognizer, pasteboard: pasteboard, notice: notice)
        let permission = FakePermission(); permission.isGranted = true
        coordinator = CaptureCoordinator(
            capturer: capturer, permission: permission, permissionUI: FakePermissionUI(), selection: selection, presenter: presenter,
            errors: errors, store: CaptureStore(root: tmp.appendingPathComponent("Captures")), settings: settings,
            actions: CaptureActions(settings: settings, pasteboard: pasteboard, savePanel: FakeSavePanel()),
            currentDisplay: { (id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900)) },
            isControlDown: { false }, displays: FakeDisplays(), sound: FakeSound(),
            recognizeText: { [unowned self] in running = textCapture.begin($0, lineBreaks: $1) })
        coordinator.onCaptured = { [unowned self] capture, _ in recorded.append(capture) }
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture(lineBreaks: Bool? = nil) async {
        await coordinator.startText(lineBreaks: lineBreaks)
        await running?.value
    }

    private func recognize(_ text: String) async -> TextNotice? {
        recognizer.text = text
        await textCapture.begin(makeTestImage(), lineBreaks: nil).value
        return notice.shown.last
    }

    func testRecognisedTextGoesToTheClipboardAsAString() async {
        recognizer.text = "Hello there"
        await capture()
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello there")
        XCTAssertNil(pasteboard.data(forType: .png)); XCTAssertNil(pasteboard.string(forType: .fileURL))
        XCTAssertEqual(notice.shown, [.copied("Hello there", link: nil)])
        XCTAssertEqual(capturer.calls.count, 1)
    }

    func testNoTextLeavesTheClipboardUntouched() async {
        for empty in ["", " \n "] {
            recognizer.text = empty
            await capture()
        }
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
        XCTAssertEqual(notice.shown, [.nothingFound, .nothingFound])
    }

    func testRecogniserErrorShowsNoTextFound() async {
        recognizer.error = CaptureError.failed("too small")
        await capture()
        XCTAssertEqual(notice.shown, [.nothingFound])
        XCTAssertEqual(errors.messages, [], "not an alert")
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
    }

    /// A single point selected: the real recogniser refuses or finds nothing.
    func testAOnePixelPictureGivesNoTextFound() async {
        let capture = TextCapture(settings: settings, recognizer: VisionTextRecognizer(), pasteboard: pasteboard, notice: notice)
        await capture.begin(makeTestImage(width: 1, height: 1), lineBreaks: nil).value
        XCTAssertEqual(notice.shown, [.nothingFound])
        XCTAssertEqual(pasteboard.string(forType: .string), "before")
    }

    func testExplicitLineBreakShortcutsOverrideTheSetting() async {
        for setting in [false, true] {
            settings.ocrKeepLineBreaks = setting
            for choice in [nil, true, false] as [Bool?] {
                await capture(lineBreaks: choice)
                XCTAssertEqual(recognizer.options.last?.keepLineBreaks, choice ?? setting)
            }
        }
        settings.ocrLanguage = "de-DE"
        await capture()
        XCTAssertEqual(recognizer.options.last?.language, "de-DE")
    }

    func testSingleURLOffersOpen() async {
        let url = URL(string: "https://example.com/a?b=1")!
        var shown = await recognize("  https://example.com/a?b=1\n")
        XCTAssertEqual(shown?.link, url)
        for text in ["see https://example.com", "https://example.com https://example.org", "plain text", "someone@example.com",
                     "file:///etc/hosts"] {
            shown = await recognize(text)
            XCTAssertNil(shown?.link, text)
        }
        settings.ocrDetectLinks = false
        shown = await recognize("https://example.com")
        XCTAssertNil(shown?.link, "turned off")
    }

    func testNoCaptureIsKeptAfterOCR() async throws {
        recognizer.text = "Hello"
        await capture()
        XCTAssertEqual(presenter.log, []); XCTAssertEqual(recorded, [])
        let files = try FileManager.default.subpathsOfDirectory(atPath: tmp.path)
        XCTAssertEqual(files, [], "no session file and nothing saved")
        XCTAssertNil(settings.previousArea, "Capture Previous Area still repeats the last picture's area")
    }

    func testCancellingTheSelectionReadsNothing() async {
        selection.result = .cancelled
        await capture()
        XCTAssertEqual(capturer.calls, []); XCTAssertEqual(notice.shown, [])
        XCTAssertEqual(selection.dismissCount, 1)
    }

    /// Recognition runs on its own: another capture can begin meanwhile, and
    /// a slow older one does not replace what a newer one copied.
    func testAnOlderRecognitionDoesNotOverwriteANewerOne() async {
        recognizer.holds = true
        recognizer.text = "old"
        await coordinator.startText()
        let older = running
        for _ in 0..<100 where recognizer.isWaiting < 1 { await Task.yield() }
        recognizer.text = "new"
        await coordinator.startText()
        for _ in 0..<100 where recognizer.isWaiting < 2 { await Task.yield() }
        XCTAssertEqual(capturer.calls.count, 2, "the second was not refused")
        recognizer.releaseLast(); await running?.value
        recognizer.releaseLast(); await older?.value
        XCTAssertEqual(pasteboard.string(forType: .string), "new")
        XCTAssertEqual(notice.shown, [.copied("new", link: nil)])
    }

    // MARK: The real recogniser

    func testVisionRecognisesRenderedText() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 700, height: 260, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 700, height: 260))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 60), .foregroundColor: NSColor.black]
        ("Hello 123" as NSString).draw(at: CGPoint(x: 40, y: 150), withAttributes: style)
        ("Second line" as NSString).draw(at: CGPoint(x: 40, y: 75), withAttributes: style)
        NSGraphicsContext.restoreGraphicsState()
        let text = try await VisionTextRecognizer().recognize(try XCTUnwrap(context.makeImage()), .init(language: nil, keepLineBreaks: true))
        XCTAssertEqual(text, "Hello 123\nSecond line")
    }

    func testVisionReadsAQRCodeInPlaceOfTheTextBesideIt() async throws {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data("https://example.com/qr".utf8), forKey: "inputMessage")
        let code = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let picture = try XCTUnwrap(CIContext().createCGImage(code, from: code.extent))
        let context = try XCTUnwrap(CGContext(data: nil, width: 900, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 400))
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: 40, y: 60, width: 280, height: 280))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        ("Scan me" as NSString).draw(at: CGPoint(x: 400, y: 170), withAttributes: [.font: NSFont.systemFont(ofSize: 60),
                                                                                   .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let text = try await VisionTextRecognizer().recognize(try XCTUnwrap(context.makeImage()), .init(language: nil, keepLineBreaks: true))
        XCTAssertEqual(text, "https://example.com/qr")
    }

    func testAnUnknownStoredLanguageMeansAutomatic() {
        XCTAssertNil(VisionTextRecognizer.usable("xx-NOPE"))
        XCTAssertNil(VisionTextRecognizer.usable(nil))
        XCTAssertEqual(VisionTextRecognizer.usable("en-US"), "en-US")
        XCTAssertTrue(VisionTextRecognizer.languages.contains("en-US"))
    }

    // MARK: Settings

    func testTextSettingsPersist() {
        let defaults = UserDefaults(suiteName: suiteName)!
        XCTAssertNil(settings.ocrLanguage); XCTAssertFalse(settings.ocrKeepLineBreaks); XCTAssertTrue(settings.ocrDetectLinks)
        settings.ocrLanguage = "fr-FR"; settings.ocrKeepLineBreaks = true; settings.ocrDetectLinks = false
        let again = AppSettings(defaults: defaults)
        XCTAssertEqual(again.ocrLanguage, "fr-FR"); XCTAssertTrue(again.ocrKeepLineBreaks); XCTAssertFalse(again.ocrDetectLinks)
        again.ocrLanguage = nil
        XCTAssertNil(AppSettings(defaults: defaults).ocrLanguage)
    }
}

/// The notice's panel. Never shown under tests.
@MainActor
final class NoticePanelTests: XCTestCase {
    private var opened: [URL] = []
    private var timers: [(TimeInterval, () -> Void)] = []
    private var controller: NoticeController!
    private let screen = CGRect(x: 100, y: 50, width: 1200, height: 800)

    override func setUp() async throws {
        controller = NoticeController(screen: { [unowned self] in screen }, open: { [unowned self] in opened.append($0) },
                                      after: { [unowned self] in timers.append(($0, $1)) })
    }

    func testItSitsNearTheTopCentreAndGoesByItself() throws {
        controller.show(.copied(String(repeating: "words ", count: 60), link: nil))
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertEqual(panel.frame.midX, screen.midX, accuracy: 1)
        XCTAssertEqual(panel.frame.maxY, screen.maxY - ChromeDrawing.capturePanelGap, accuracy: 1)
        XCTAssertLessThan(panel.frame.width, screen.width / 2)
        XCTAssertEqual(panel.preview.count, 81, "80 characters and an ellipsis")
        XCTAssertEqual(timers.map(\.0), [2.5])
        timers[0].1()
        XCTAssertNil(controller.panel)
    }

    func testTheTimerOfAnEarlierNoticeLeavesTheNextAlone() {
        controller.show(.nothingFound)
        controller.show(.copied("two", link: nil))
        timers[0].1()
        XCTAssertNotNil(controller.panel, "its own time is not up")
        timers[1].1()
        XCTAssertNil(controller.panel)
    }

    func testAClickDismissesIt() throws {
        controller.show(.copied("a\nb", link: nil))
        XCTAssertEqual(controller.panel?.preview, "a b", "on one line")
        XCTAssertNil(controller.panel?.openButton)
        try XCTUnwrap(controller.panel).click()
        XCTAssertNil(controller.panel); XCTAssertEqual(opened, [])
    }

    func testOpenOpensTheLink() throws {
        let url = URL(string: "https://example.com")!
        controller.show(.copied("https://example.com", link: url))
        try XCTUnwrap(controller.panel?.openButton).performClick()
        XCTAssertEqual(opened, [url])
        XCTAssertNil(controller.panel)
    }

    func testItNeverAppearsInCapturesNorTakesTheKeyboard() throws {
        controller.show(.nothingFound)
        let panel = try XCTUnwrap(controller.panel)
        XCTAssertFalse(CaptureVisibility.appearsInCaptures(panel))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.allowsToolTipsWhenApplicationIsInactive, "every capture panel shows its tooltips over other apps")
    }
}
