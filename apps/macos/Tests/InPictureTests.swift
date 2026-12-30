import AppKit
import XCTest
@testable import NotBoringScreenshot

/// What is put into the picture of a recording, each piece on its own.
@MainActor
final class InPictureTests: XCTestCase {
    private let area = CGRect(x: 100, y: 200, width: 800, height: 500)
    /// What was asked to happen later, with its delay.
    private var later: [(delay: TimeInterval, run: () -> Void)] = []

    private func after(_ delay: TimeInterval, _ run: @escaping () -> Void) { later.append((delay, run)) }

    // MARK: Settings

    func testInPictureSettingsHaveTheirDefaultsAndPersist() throws {
        let suite = "InPictureTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.showCursorInRecordings)
        XCTAssertFalse(settings.highlightClicks); XCTAssertFalse(settings.showKeystrokes); XCTAssertFalse(settings.showCamera)
        XCTAssertEqual(settings.clickStyle, ClickStyle(color: .accent, size: 44))
        XCTAssertEqual(settings.keystrokeStyle, KeystrokeStyle(onlyShortcuts: true, position: .bottomCenter))
        XCTAssertNil(settings.cameraDeviceID); XCTAssertEqual(settings.cameraSize, .medium)

        settings.showCursorInRecordings = false; settings.highlightClicks = true; settings.showKeystrokes = true; settings.showCamera = true
        settings.clickStyle = ClickStyle(color: .red, size: 60)
        settings.keystrokeStyle = KeystrokeStyle(onlyShortcuts: false, position: .bottomRight)
        settings.cameraDeviceID = "usb"; settings.cameraSize = .large
        let again = AppSettings(defaults: defaults)
        XCTAssertFalse(again.showCursorInRecordings)
        XCTAssertTrue(again.highlightClicks); XCTAssertTrue(again.showKeystrokes); XCTAssertTrue(again.showCamera)
        XCTAssertEqual(again.clickStyle, settings.clickStyle); XCTAssertEqual(again.keystrokeStyle, settings.keystrokeStyle)
        XCTAssertEqual(again.cameraDeviceID, "usb"); XCTAssertEqual(again.cameraSize, .large)

        // From before the colours had names, and a size no ring has.
        defaults.set("#FFCC00", forKey: "clickColor"); defaults.set(100_000, forKey: "clickSize")
        XCTAssertEqual(AppSettings(defaults: defaults).clickStyle, ClickStyle(color: .accent, size: ClickStyle.sizes.upperBound))
    }

    // MARK: In the stream

    func testOnlyWindowsMadeForTheRecordingAreWaitedFor() {
        let made: [NSWindow] = [ClickRingsPanel(area: area, style: ClickStyle()), KeystrokesPanel(area: area, style: KeystrokeStyle()),
                                CameraBubblePanel(picture: CALayer(), size: .small, area: area)]
        for window in made { XCTAssertTrue(window is MadeForRecordings, "\(window)"); XCTAssertTrue(CaptureVisibility.appearsInCaptures(window)) }
        XCTAssertFalse(RecordingControlsPanel() is MadeForRecordings)
    }

    /// The window server takes a moment to list a window that was just put up.
    func testTheListIsReadAgainUntilNothingIsMissing() async throws {
        var lists: [Set<Int>] = [[1], [1, 2], [1, 2, 3], [9]], reads = 0, pauses = 0
        func read() async throws -> Set<Int> { reads += 1; return lists.removeFirst() }
        var list = try await ScreenSources.complete(tries: 5, pause: { pauses += 1 }, read) { $0.isSuperset(of: [2, 3]) }
        XCTAssertEqual(list, [1, 2, 3]); XCTAssertEqual(reads, 3); XCTAssertEqual(pauses, 2)
        // One that never comes does not keep the recording from starting.
        (lists, reads) = ([[1], [2], [3]], 0)
        list = try await ScreenSources.complete(tries: 2, pause: {}, read) { $0.contains(7) }
        XCTAssertEqual(list, [2]); XCTAssertEqual(reads, 2)
        (lists, reads, pauses) = ([[1]], 0, 0)
        _ = try await ScreenSources.complete(tries: 5, pause: { pauses += 1 }, read) { _ in true }
        XCTAssertEqual(reads, 1); XCTAssertEqual(pauses, 0)
    }

    // MARK: Clicks

    func testClickRingAppearsAtTheClickAndFades() {
        let panel = ClickRingsPanel(area: area, style: ClickStyle(), after: after)
        XCTAssertEqual(panel.frame, area); XCTAssertTrue(panel.ignoresMouseEvents, "clicks go through")
        panel.click(at: CGPoint(x: 150, y: 260))
        panel.click(at: CGPoint(x: 300, y: 400))
        XCTAssertEqual(panel.rings.map(\.position), [CGPoint(x: 50, y: 60), CGPoint(x: 200, y: 200)])
        for ring in panel.rings { XCTAssertEqual(ring.bounds.size, CGSize(width: 44, height: 44)) }
        XCTAssertEqual(later.map(\.delay), [Motion.duration, Motion.duration])
        later[0].run()
        XCTAssertEqual(panel.rings.map(\.position), [CGPoint(x: 200, y: 200)], "gone after its lifetime")
        later[1].run()
        XCTAssertTrue(panel.rings.isEmpty)
    }

    func testTheSizeSliderShowsTheNearestStop() {
        XCTAssertEqual(ClickStyle().stop, 1, "the usual size is in the middle")
        XCTAssertEqual([24, 40, 96].map { ClickStyle(size: $0).stop }, [0, 1, 2])
    }

    func testTheOptionsShowARingWhereTheyAreClicked() throws {
        let surface = ClickPreview.Surface()
        surface.frame = CGRect(x: 0, y: 0, width: 300, height: 120)
        surface.style = ClickStyle(color: .green, size: 60)
        surface.click(at: CGPoint(x: 40, y: 30))
        let ring = try XCTUnwrap(surface.layer?.sublayers?.last as? CAShapeLayer)
        XCTAssertEqual(ring.position, CGPoint(x: 40, y: 30))
        XCTAssertEqual(ring.strokeColor, NSColor.systemGreen.cgColor)
    }

    func testThePreviewShowsAShortcutOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let panel = KeystrokesPanel.preview(KeystrokeStyle(position: .topLeft, size: .huge), on: screen)
        defer { panel.orderOut(nil) }
        XCTAssertNotNil(panel.text)
        XCTAssertTrue(screen.contains(panel.frame))
        XCTAssertEqual(panel.text, "⌘⇧F")
        XCTAssertTrue(later.isEmpty, "it stays until the options close")
    }

    func testClicksOutsideTheAreaAreIgnored() {
        let panel = ClickRingsPanel(area: area, style: ClickStyle(), after: after)
        for point in [CGPoint(x: 99, y: 300), CGPoint(x: 901, y: 300), CGPoint(x: 300, y: 199), CGPoint(x: 300, y: 701)] { panel.click(at: point) }
        XCTAssertTrue(panel.rings.isEmpty); XCTAssertTrue(later.isEmpty)
        let moved = area.offsetBy(dx: 1000, dy: 0)
        panel.place(moved)
        panel.click(at: CGPoint(x: 300, y: 300))
        XCTAssertTrue(panel.rings.isEmpty)
        panel.click(at: CGPoint(x: 1300, y: 300))
        XCTAssertEqual(panel.rings.map(\.position), [CGPoint(x: 200, y: 100)])
    }

    // MARK: Keystrokes

    private func text(_ keyCode: UInt16, _ characters: String?, _ modifiers: NSEvent.ModifierFlags = [], onlyShortcuts: Bool = false) -> String? {
        KeystrokeFormatter.text(KeyPress(keyCode: keyCode, characters: characters, modifiers: modifiers), onlyShortcuts: onlyShortcuts)
    }

    func testKeystrokeFormatting() {
        XCTAssertEqual(text(21, "4", [.shift, .command]), "⌘⇧4")
        XCTAssertEqual(text(8, "c", .control), "⌃C")
        XCTAssertEqual(text(2, "d", [.command, .shift, .option, .control]), "⌘⌃⌥⇧D", "⌘ first, the others as menus order them")
        XCTAssertEqual(text(36, "\r"), "↩"); XCTAssertEqual(text(76, "\u{3}"), "↩")
        XCTAssertEqual(text(48, "\t"), "⇥"); XCTAssertEqual(text(49, " "), "Space"); XCTAssertEqual(text(53, "\u{1b}"), "⎋")
        XCTAssertEqual(text(51, "\u{7f}", .command), "⌘⌫"); XCTAssertEqual(text(117, "\u{F728}"), "⌦")
        XCTAssertEqual([123, 124, 125, 126].map { text($0, "\u{F702}", [.numericPad, .function]) }, ["←", "→", "↓", "↑"])
        XCTAssertEqual(text(122, "\u{F704}", .function), "F1"); XCTAssertEqual(text(111, "\u{F70F}", .function), "F12")
        XCTAssertEqual(text(0, "a"), "A"); XCTAssertEqual(text(0, "a", .capsLock), "A")
        XCTAssertNil(text(200, nil)); XCTAssertNil(text(200, "")); XCTAssertNil(text(200, "\u{F740}"), "a key with no name")
    }

    func testPlainTypingIsHiddenByDefault() {
        let standard = KeystrokeStyle()
        XCTAssertTrue(standard.onlyShortcuts)
        for (code, key) in [(0, "a"), (36, "\r"), (49, " "), (21, "4")] as [(UInt16, String)] {
            XCTAssertNil(text(code, key, onlyShortcuts: true)); XCTAssertNil(text(code, key, .shift, onlyShortcuts: true), "a capital is typing too")
            for modifier in [NSEvent.ModifierFlags.command, .control, [.command, .option], [.control, .option]] {
                XCTAssertNotNil(text(code, key, modifier, onlyShortcuts: true))
            }
        }
    }

    /// Option types text of its own: "@" is ⌥L on a German keyboard, and
    /// words and passwords have such letters.
    func testLettersTypedWithOptionAreTyping() {
        for (code, key) in [(0, "a"), (37, "l"), (21, "4"), (49, " ")] as [(UInt16, String)] {
            XCTAssertNil(text(code, key, .option, onlyShortcuts: true), key)
            XCTAssertNil(text(code, key, [.option, .shift], onlyShortcuts: true), key)
            XCTAssertNotNil(text(code, key, .option, onlyShortcuts: false), "every key was asked for")
        }
        // What types nothing readable is a shortcut with Option alone too.
        XCTAssertEqual(text(51, "\u{7F}", .option, onlyShortcuts: true), "⌥⌫")
        XCTAssertEqual(text(123, nil, [.option, .shift], onlyShortcuts: true), "⌥⇧←")
        XCTAssertEqual(text(96, nil, .option, onlyShortcuts: true), "⌥F5")
        XCTAssertNil(text(123, nil, .shift, onlyShortcuts: true))
    }

    func testKeystrokesShowForAMoment() {
        let panel = KeystrokesPanel(area: area, style: KeystrokeStyle(), after: after)
        XCTAssertNil(panel.text); XCTAssertEqual(panel.alphaValue, 0); XCTAssertTrue(panel.ignoresMouseEvents)
        panel.pressed(KeyPress(keyCode: 0, characters: "a", modifiers: []))
        XCTAssertNil(panel.text, "typing"); XCTAssertTrue(later.isEmpty)
        panel.pressed(KeyPress(keyCode: 8, characters: "c", modifiers: .command))
        XCTAssertEqual(panel.text, "⌘C"); XCTAssertEqual(later.map(\.delay), [1.5])
        panel.pressed(KeyPress(keyCode: 9, characters: "v", modifiers: .command))
        later[0].run()
        XCTAssertEqual(panel.text, "⌘V", "the newer one has its own time")
        later[1].run()
        XCTAssertNil(panel.text)
    }

    func testKeystrokesSitInsideTheArea() {
        let size = CGSize(width: 90, height: 50), inset = ChromeDrawing.keystrokesMargin(in: area)
        func place(_ position: KeystrokePosition) -> CGRect { KeystrokesPanel.frame(size: size, area: area, position: position) }
        XCTAssertEqual(place(.bottomLeft), CGRect(x: 100 + inset, y: 200 + inset, width: 90, height: 50))
        XCTAssertEqual(place(.bottomCenter), CGRect(x: 455, y: 200 + inset, width: 90, height: 50))
        XCTAssertEqual(place(.bottomRight), CGRect(x: 900 - inset - 90, y: 200 + inset, width: 90, height: 50))
        for position in KeystrokePosition.allCases {
            let panel = KeystrokesPanel(area: area, style: KeystrokeStyle(onlyShortcuts: true, position: position), after: after)
            panel.pressed(KeyPress(keyCode: 49, characters: " ", modifiers: [.command, .shift]))
            XCTAssertEqual(panel.frame, KeystrokesPanel.frame(size: panel.frame.size, area: area, position: position))
            let moved = area.offsetBy(dx: 40, dy: 30)
            panel.move(to: moved)
            XCTAssertEqual(panel.frame, KeystrokesPanel.frame(size: panel.frame.size, area: moved, position: position))
        }
    }

    // MARK: Camera

    private func bubble(_ size: CameraSize = .medium, in area: CGRect? = nil) -> CameraBubblePanel {
        CameraBubblePanel(picture: CALayer(), size: size, area: area ?? self.area)
    }

    func testTheCameraStartsAtTheBottomRight() {
        let inset = ChromeDrawing.inPictureInset
        for size in CameraSize.allCases {
            let frame = bubble(size).frame
            XCTAssertEqual(frame.size, CGSize(width: size.side, height: size.side))
            XCTAssertEqual(frame.maxX, area.maxX - inset); XCTAssertEqual(frame.minY, area.minY + inset)
        }
        XCTAssertLessThan(CameraSize.small.side, CameraSize.medium.side); XCTAssertLessThan(CameraSize.medium.side, CameraSize.large.side)
        // A small area holds all of it.
        for small in [CGRect(x: 10, y: 10, width: 150, height: 90), CGRect(x: 10, y: 10, width: 12, height: 12)] {
            let frame = bubble(.large, in: small).frame
            XCTAssertTrue(small.contains(frame), "\(frame)"); XCTAssertEqual(frame.width, frame.height)
        }
    }

    func testCameraStaysInsideTheRecordedArea() {
        let panel = bubble()
        panel.drag(to: CGPoint(x: 300, y: 400))
        XCTAssertEqual(panel.frame.origin, CGPoint(x: 300, y: 400))
        panel.drag(to: CGPoint(x: -500, y: 5000))
        XCTAssertEqual(panel.frame.minX, area.minX); XCTAssertEqual(panel.frame.maxY, area.maxY)
        panel.drag(to: CGPoint(x: 5000, y: -500))
        XCTAssertEqual(panel.frame.maxX, area.maxX); XCTAssertEqual(panel.frame.minY, area.minY)
        // The area went somewhere else, and it with it.
        panel.drag(to: CGPoint(x: 300, y: 400))
        panel.move(to: area.offsetBy(dx: 1000, dy: 50))
        XCTAssertEqual(panel.frame.origin, CGPoint(x: 1300, y: 450))
    }

    func testCameraFullscreenTogglesTheFrame() {
        let panel = bubble()
        panel.drag(to: CGPoint(x: 300, y: 400))
        let before = panel.frame
        XCTAssertFalse(panel.isFullscreen); XCTAssertEqual(panel.cornerRadius, before.width / 2, "round")
        panel.toggleFullscreen()
        XCTAssertTrue(panel.isFullscreen); XCTAssertEqual(panel.frame, area, "all of what is recorded"); XCTAssertEqual(panel.cornerRadius, 0)
        panel.drag(to: CGPoint(x: 0, y: 0))
        XCTAssertEqual(panel.frame, area, "nowhere to go")
        panel.toggleFullscreen()
        XCTAssertFalse(panel.isFullscreen); XCTAssertEqual(panel.frame, before); XCTAssertEqual(panel.cornerRadius, before.width / 2)
    }

    // MARK: In the picture

    func testInPictureWindowsAreNotExcluded() {
        let panels: [NSWindow] = [ClickRingsPanel(area: area, style: ClickStyle(), after: after),
                                  KeystrokesPanel(area: area, style: KeystrokeStyle(), after: after), bubble()]
        for panel in panels {
            XCTAssertTrue(CaptureVisibility.appearsInCaptures(panel), "\(type(of: panel))")
            XCTAssertFalse(panel.canBecomeKey); XCTAssertFalse(panel.canBecomeMain)
            XCTAssertGreaterThan(panel.level.rawValue, NSWindow.Level.popUpMenu.rawValue, "over open menus")
            XCTAssertLessThan(panel.level.rawValue, CapturePanel.usualLevel.rawValue, "under the controls")
        }
    }
}
