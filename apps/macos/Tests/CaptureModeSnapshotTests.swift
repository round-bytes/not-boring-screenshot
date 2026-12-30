import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Renders the capture overlays and panels to PNGs, to be looked at without
/// launching the app. Skipped unless `NBS_SNAPSHOT_DIR` is set (pass it to
/// the test script as `TEST_RUNNER_NBS_SNAPSHOT_DIR`).
@MainActor
final class CaptureModeSnapshotTests: XCTestCase {
    private func directory() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { throw XCTSkip("NBS_SNAPSHOT_DIR is not set") }
        return URL(fileURLWithPath: path)
    }

    private static let appearances: [(String, NSAppearance.Name)] = [("light", .aqua), ("dark", .darkAqua)]

    /// `views`, back to front, each its own window as on screen, over a
    /// stand-in desktop, as a PNG. A view's frame is its place on the screen.
    /// `inWindow` runs once a view is in its window, for a look that moving
    /// into one resets (the pointer over a button).
    private func render(_ views: [NSView], size: NSSize, appearance: NSAppearance.Name, to url: URL,
                        inWindow: (() -> Void)? = nil) throws {
        let desktop = Desktop(frame: NSRect(origin: .zero, size: size))
        desktop.isDark = appearance == .darkAqua
        if ScreenPhoto.isOn {
            let rep = try ScreenPhoto.picture(of: [desktop] + views, size: size, appearance: appearance, inWindow: inWindow)
            return try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        }
        var layers: [(NSBitmapImageRep, NSRect)] = []
        for view in [desktop] + views {
            let place = view.frame
            let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: place.width, height: place.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.appearance = NSAppearance(named: appearance)
            window.contentView = view
            inWindow?()
            view.layoutSubtreeIfNeeded()
            view.displayIfNeeded()
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            layers.append((rep, place))
            window.contentView = nil
        }
        let all = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        all.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: all)
        for (rep, place) in layers {
            rep.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(all.representation(using: .png, properties: [:])).write(to: url)
    }

    /// The panels with drawn plates: live materials cannot be drawn into a
    /// bitmap.
    func testRenderTheAllInOnePanels() async throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 900, height: 560)
        for (suffix, appearance) in Self.appearances {
            for (name, rect, lock) in [("normal", CGRect(x: 200, y: 200, width: 500, height: 280), AspectLock.freeform),
                                       ("locked", CGRect(x: 0, y: 60, width: 320, height: 180), .r16x9),
                                       ("full", screen, .freeform), ("smallest", CGRect(x: 500, y: 300, width: 8, height: 8), .freeform)] {
                let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
                let controller = AllInOneController(overlay: overlay)
                let task = Task { await controller.choose(from: rect, displayID: 1, screenFrame: screen) }
                for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
                overlay.updateAdjusted { $0.aspect = lock }
                if name == "smallest" { controller.sizePanel.expand.body.mouseEntered(with: try XCTUnwrap(NSApp.currentEvent ?? keyEvent("a"))) }
                let view = SelectionView(screenFrame: screen, displayID: 1, controller: overlay)
                let panels = [controller.modePanel, controller.sizePanel].map { panel -> NSView in
                    let content = panel.contentView!
                    let frame = panel.frame
                    panel.contentView = nil
                    content.frame = frame
                    return content
                }
                try render([view] + panels, size: screen.size, appearance: appearance, to: dir.appendingPathComponent("all-in-one-\(name)-\(suffix).png"))
                overlay.cancel()
                _ = await task.value
            }
        }
    }

    /// The selection's size label is live glass, so it comes out blank here.
    func testRenderTheMagnifier() async throws {
        let dir = try directory()
        let suite = "CaptureModeSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        settings.crosshairMode = .enabled; settings.showMagnifier = true
        let screen = CGRect(x: 0, y: 0, width: 720, height: 450)
        for (suffix, appearance) in Self.appearances {
            let desktop = Desktop(frame: screen)
            desktop.isDark = appearance == .darkAqua
            let rep = try XCTUnwrap(desktop.bitmapImageRepForCachingDisplay(in: screen))
            desktop.cacheDisplay(in: screen, to: rep)
            let pixels = try XCTUnwrap(rep.cgImage)
            for (name, from, to) in [("normal", nil, CGPoint(x: 181, y: 348)), ("corner", nil, CGPoint(x: 718, y: 2)),
                                     ("drag", CGPoint(x: 60, y: 300), CGPoint(x: 330, y: 205)),
                                     ("short-drag", CGPoint(x: 400, y: 300), CGPoint(x: 380, y: 280))] as [(String, CGPoint?, CGPoint)] {
                let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey(), settings: settings)
                overlay.freeze([1: pixels])
                let task = Task { await overlay.select(mode: .area) }
                for _ in 0..<100 where !overlay.isSelecting { await Task.yield() }
                overlay.mouseMoved(to: from ?? to)
                if let from {
                    overlay.mouseDown(at: from, screenFrame: screen, displayID: 1)
                    overlay.mouseDragged(to: to)
                }
                // The pointer is in no photograph: its picture lies where it is.
                let numbers = overlay.drag?.rect.map(SelectionCursor.size) ?? SelectionCursor.position(of: to, in: screen)
                let pointer = SelectionCursor.cursor(numbers: numbers), picture = NSImageView(image: pointer.image), size = pointer.image.size
                picture.frame = CGRect(x: to.x - pointer.hotSpot.x, y: to.y + pointer.hotSpot.y - size.height, width: size.width, height: size.height)
                try render([SelectionView(screenFrame: screen, displayID: 1, controller: overlay), picture], size: screen.size, appearance: appearance,
                           to: dir.appendingPathComponent("magnifier-\(name)-\(suffix).png"))
                overlay.cancel()
                _ = await task.value
            }
        }
    }

    func testRenderTheCountdown() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 720, height: 450)
        for (suffix, appearance) in Self.appearances {
            for (name, area, text) in [("normal", CGRect(x: 180, y: 110, width: 360, height: 240), "5"),
                                       ("two-digits", screen, "10"), ("smallest", CGRect(x: 4, y: 4, width: 12, height: 12), "1")] {
                let dim = DimPanel(screenFrame: screen), panel = CountdownPanel()
                dim.hole = area
                panel.text = text
                panel.place(CountdownPanel.frame(size: panel.size, screen: screen))
                try render([content(of: dim), content(of: panel)], size: screen.size, appearance: appearance, to: dir.appendingPathComponent("countdown-\(name)-\(suffix).png"))
            }
        }
    }

    /// A panel's content, taken out of it, where the panel was.
    private func content(of panel: NSPanel) throws -> NSView {
        let content = try XCTUnwrap(panel.contentView), frame = panel.frame
        panel.contentView = nil
        content.frame = frame
        return content
    }

    /// The grid of options above the list of ways to record, over a
    /// selection, with drawn plates: live materials cannot be drawn into a
    /// bitmap, so the system's would come out as blank shapes.
    func testRenderTheRecordBar() async throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let suite = "CaptureModeSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let looks: [(String, CGRect, Bool)] = [("middle", CGRect(x: 200, y: 120, width: 600, height: 380), false),
                                               ("on", CGRect(x: 200, y: 120, width: 600, height: 380), true),
                                               ("below", CGRect(x: 340, y: 380, width: 320, height: 180), false),
                                               ("beside", CGRect(x: 150, y: 0, width: 240, height: 600), false),
                                               ("full", screen, false), ("hover", CGRect(x: 200, y: 120, width: 600, height: 380), false)]
        for (suffix, appearance) in Self.appearances {
            for (name, rect, isOn) in looks {
                let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
                let defaults = UserDefaults(suiteName: suite)!, settings = AppSettings(defaults: defaults)
                (settings.recordMicrophone, settings.recordComputerAudio) = (isOn, isOn)
                (settings.showCamera, settings.highlightClicks, settings.showKeystrokes) = (isOn, isOn, isOn)
                let chooser = RecordChooser(overlay: overlay, settings: settings,
                                            shortcuts: RecordingShortcutStore(defaults: defaults, isCloudAvailable: false), inputs: .fake())
                let task = Task { await chooser.choose(from: (rect, 1, screen)) }
                for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
                // Everything on: a shape kept as well.
                if isOn { overlay.updateAdjusted { $0.aspect = .r16x9 } }
                let event = try XCTUnwrap(NSApp.currentEvent ?? keyEvent("a"))
                // A corner cell, a cell of the size row, and a row of the list.
                let hovered: [ChromeButton] = name == "hover" ? [chooser.bar.optionsPanel.microphone, chooser.bar.optionsPanel.sizeControls.aspect.body,
                                                                 chooser.bar.listPanel.record] : []
                let view = SelectionView(screenFrame: screen, displayID: 1, controller: overlay)
                try render([view] + chooser.bar.panels.map(content(of:)), size: screen.size, appearance: appearance,
                           to: dir.appendingPathComponent("record-bar-\(name)-\(suffix).png")) {
                    for button in hovered { button.mouseEntered(with: event) }
                }
                overlay.cancel()
                _ = await task.value
            }
        }
    }

    /// The microphone was turned on where macOS does not allow it.
    func testRenderTheMicrophoneRefused() async throws {
        let dir = try directory(), tmp = try makeTempFolder("CaptureModeSnapshotTests")
        let suite = "CaptureModeSnapshotTests.\(UUID().uuidString)"
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer {
            Glass.usesSystemMaterials = true
            UserDefaults().removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: tmp)
        }
        let screen = CGRect(x: 0, y: 0, width: 900, height: 560), microphones = FakeMicrophones()
        microphones.status = .denied
        for (suffix, appearance) in Self.appearances {
            let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!), notices = NoticeController(screen: { screen }, after: { _, _ in })
            let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
            let session = RecordingSession(store: CaptureStore(root: tmp), sources: FakeSourceMaker(), microphones: microphones,
                                           watch: FakeRecordingWatch(), ticker: FakeTicker())
            let flow = RecordingFlow(session: session, overlay: overlay, settings: settings,
                                     shortcuts: RecordingShortcutStore(defaults: settings.userDefaults, isCloudAvailable: false),
                                     inputs: .fake(microphones: microphones), notices: notices, openSettings: { _ in })
            let task = Task { await flow.open(from: (CGRect(x: 200, y: 160, width: 500, height: 280), 1, screen), on: (1, screen)) }
            for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
            flow.chooser.bar.optionsPanel.microphone.performClick(nil)
            let view = SelectionView(screenFrame: screen, displayID: 1, controller: overlay)
            try render([view] + flow.chooser.bar.panels.map(content(of:)) + [content(of: XCTUnwrap(notices.panel))], size: screen.size,
                       appearance: appearance, to: dir.appendingPathComponent("record-bar-refused-\(suffix).png"))
            overlay.cancel()
            await task.value
        }
    }

    /// Rings, keys and the camera, over what is being recorded.
    func testRenderWhatIsPutInThePicture() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 900, height: 560), area = CGRect(x: 100, y: 100, width: 700, height: 420)
        for (suffix, appearance) in Self.appearances {
            for size in CameraSize.allCases {
                let stage = RecordingStage { [StageScreen(id: 1, frame: screen, visibleFrame: screen)] }
                stage.dim(around: (area, 1, screen))
                let rings = ClickRingsPanel(area: area, style: ClickStyle(), after: { _, _ in })
                rings.click(at: CGPoint(x: 300, y: 400))
                // As it is at the beginning; the last frame is an unseen one.
                rings.rings.forEach { $0.opacity = 1; $0.removeAllAnimations() }
                let keys = KeystrokesPanel(area: area, style: KeystrokeStyle(), after: { _, _ in })
                keys.pressed(KeyPress(keyCode: 3, characters: "f", modifiers: [.command, .shift]))
                let picture = CAGradientLayer()
                picture.colors = [NSColor.systemTeal.cgColor, NSColor.systemIndigo.cgColor]
                let camera = CameraBubblePanel(picture: picture, size: size, area: area)
                try render(stage.panels.map(content(of:)) + [content(of: camera), content(of: keys), content(of: rings)], size: screen.size,
                           appearance: appearance, to: dir.appendingPathComponent("in-picture-\(size.rawValue)-\(suffix).png"))
            }
        }
    }

    func testRenderARecordingInProgress() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 900, height: 560)
        let area: ChosenArea = (CGRect(x: 200, y: 200, width: 500, height: 280), 1, screen)
        for (suffix, appearance) in Self.appearances {
            for (name, state, elapsed) in [("recording", RecordingState.recording, 65.0), ("paused", .paused, 3725), ("starting", .starting, 0)] {
                let stage = RecordingStage { [StageScreen(id: 1, frame: screen, visibleFrame: screen)] }
                stage.dim(around: area)
                stage.showControls(beside: area)
                stage.show(state, elapsed: elapsed)
                try render(stage.panels.map(content(of:)), size: screen.size, appearance: appearance,
                           to: dir.appendingPathComponent("stage-\(name)-\(suffix).png"))
            }
            let stage = RecordingStage { [StageScreen(id: 1, frame: screen, visibleFrame: screen)] }
            stage.dim(around: area)
            let countdown = CountdownPanel(name: "Recording")
            countdown.text = "3"
            countdown.place(CountdownPanel.frame(size: countdown.size, screen: screen))
            try render(stage.panels.map(content(of:)) + [content(of: countdown)], size: screen.size, appearance: appearance,
                       to: dir.appendingPathComponent("stage-countdown-\(suffix).png"))
        }
    }

    /// Choosing the area to scroll, then the panel with every hint and the
    /// picture so far beside it.
    func testRenderScrollingPanels() async throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let suite = "CaptureModeSnapshotTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let screen = CGRect(x: 0, y: 0, width: 1100, height: 640)
        let area: ChosenArea = (CGRect(x: 250, y: 130, width: 600, height: 430), 1, screen)
        let page = TestPage(width: 1200, height: 5000)
        let whole = try XCTUnwrap(ImageCodec.makeImage(rgba: Data(page.rgba), width: page.width, height: page.height, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!))
        /// Its first rows as the stitcher makes them small.
        func preview(_ rows: Int, _ axis: Axis) throws -> ScrollingPreview {
            let part = try XCTUnwrap(whole.cropping(to: axis == .vertical ? CGRect(x: 0, y: 0, width: 1200, height: rows) : CGRect(x: 0, y: 0, width: 1200, height: 1200 * 1200 / rows)))
            let scale = min(1, 640 / CGFloat(max(part.width, part.height)))
            let context = try XCTUnwrap(CGContext(data: nil, width: Int(CGFloat(part.width) * scale), height: Int(CGFloat(part.height) * scale), bitsPerComponent: 8,
                                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.interpolationQuality = .high
            context.draw(part, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
            return ScrollingPreview(image: try XCTUnwrap(context.makeImage()), axis: axis)
        }
        for (suffix, appearance) in Self.appearances {
            let overlay = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
            let session = ScrollingSession(sources: FakeScrollingSources(), watch: FakeRecordingWatch())
            let flow = ScrollingFlow(session: session, overlay: overlay, shortcuts: ScrollingShortcutStore(defaults: UserDefaults(suiteName: suite)!, isCloudAvailable: false),
                                     autoScroll: AutoScrollSwitch(AppSettings(defaults: UserDefaults(suiteName: suite)!), permission: FakeScrolls(), notices: FakeNotices()),
                                     scrolls: FakeScrolls(), keys: SessionKeys(chords: FakeChordRegistrar(), escape: FakeCancelKey(), isDown: { _ in false }))
            let task = Task { try await flow.capture(from: nil, on: (id: 1, frame: screen)) }
            for _ in 0..<100 where !overlay.isAdjusting { await Task.yield() }
            let view = SelectionView(screenFrame: screen, displayID: 1, controller: overlay)
            try render([view, content(of: flow.start), content(of: flow.help)], size: screen.size, appearance: appearance,
                       to: dir.appendingPathComponent("scrolling-choose-\(suffix).png"))
            overlay.cancel()
            _ = try await task.value
            for (name, key) in [("usual", "↩"), ("long", "⌃⌥⇧⌘F12")] {
                let start = ScrollingPanel.start()
                start.key = key
                start.autoScroll?.isOn = true
                try render([content(of: start)], size: start.frame.size, appearance: appearance, to: dir.appendingPathComponent("scrolling-start-\(name)-\(suffix).png"))
            }
            for state in AutoScroller.State.allCases {
                guard let line = state.line else { continue }
                let controls = ScrollingPanel.controls()
                (controls.text, controls.length, controls.key) = (line, 4200, "↩")
                try render([content(of: controls)], size: controls.frame.size, appearance: appearance, to: dir.appendingPathComponent("scrolling-auto-\(state)-\(suffix).png"))
            }

            let looks: [(String, ScrollingHint, Int, Int, Axis)] = [
                ("begin", .scroll, 0, 0, .vertical), ("scroll", .scroll, 1900, 1900, .vertical), ("lost", .lost, 2400, 2400, .vertical),
                ("uncertain", .uncertain, 5000, 5000, .vertical), ("stuck", .stuck, 860, 900, .vertical), ("full", .full, 16_384, 4900, .vertical),
                ("sideways", .scroll, 3600, 3600, .horizontal),
            ]
            for (name, hint, length, rows, axis) in looks {
                let stage = ScrollingStage { [StageScreen(id: 1, frame: screen, visibleFrame: screen)] }
                stage.open(around: area, key: "↩", onDone: {}, onCancel: {})
                stage.controls?.text = hint.line
                stage.controls?.length = length
                if rows > 0 { stage.show(try preview(rows, axis)) }
                try render(stage.panels.map(content(of:)), size: screen.size, appearance: appearance, to: dir.appendingPathComponent("scrolling-\(name)-\(suffix).png"))
            }
        }
    }

    /// The menu bar's button, on a stand-in menu bar.
    func testRenderTheMenuBarWhileRecording() throws {
        let dir = try directory()
        for (suffix, appearance) in Self.appearances {
            var views: [NSView] = []
            for (index, look) in [StatusItemLook.menu, .recording(time: nil), .recording(time: "1:05"), .recording(time: "1:02:05")].enumerated() {
                let button = NSButton(frame: CGRect(x: 10 + 90 * index, y: 0, width: 80, height: 24))
                button.isBordered = false
                look.dress(button)
                button.setFrameSize(CGSize(width: button.fittingSize.width + 12, height: 24))
                views.append(button)
            }
            try render(views, size: CGSize(width: 380, height: 24), appearance: appearance, to: dir.appendingPathComponent("menu-bar-\(suffix).png"))
        }
    }

    func testRenderARecordingsNotice() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 720, height: 200)
        for (suffix, appearance) in Self.appearances {
            for (name, detail) in [("short", RecordingEnd.sleep.notice!),
                                   ("long", "The recording could not start. The operation couldn’t be completed because the disk is full, and there is no other place to put the file until some room is made.")] {
                let controller = NoticeController(screen: { screen }, after: { _, _ in })
                controller.show(Notice(title: "Screen Recording", detail: detail, role: .record, lines: 4))
                try render([content(of: XCTUnwrap(controller.panel))], size: screen.size, appearance: appearance,
                           to: dir.appendingPathComponent("notice-recording-\(name)-\(suffix).png"))
            }
        }
    }

    /// How an upload with no card on screen ended: a title alone, or a title
    /// over the card's words.
    func testRenderTheUploadNotices() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 720, height: 200)
        let statuses: [(String, CardStatus)] = [("copied", .done(link: "https://example.com/s/one", isPublic: true)),
                                                ("private", .done(link: "https://example.com/s/one", isPublic: false)),
                                                ("failed", .failed("Google Drive needs to be reconnected"))]
        for (suffix, appearance) in Self.appearances {
            for (name, status) in statuses {
                let controller = NoticeController(screen: { screen }, after: { _, _ in })
                controller.show(try XCTUnwrap(AppEnvironment.notice(for: status)))
                try render([content(of: XCTUnwrap(controller.panel))], size: screen.size, appearance: appearance,
                           to: dir.appendingPathComponent("notice-upload-\(name)-\(suffix).png"))
            }
        }
    }

    /// Done, went wrong, and not tried.
    func testRenderTheOutcomeNotices() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = false
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 720, height: 200)
        let file = URL(fileURLWithPath: "/tmp/Screenshot 2026-12-29 at 10.30.00.png")
        let notices: [(String, Notice)] = [("copied", .copy(worked: true)), ("not-copied", .copy(worked: false)),
                                           ("saved", try XCTUnwrap(.saved([file]))), ("refused", .refused("No recent screenshot")),
                                           ("keys", AppEnvironment.notice(forTaken: SystemScreenshotKey.allCases))]
        for (suffix, appearance) in Self.appearances {
            for (name, notice) in notices {
                let controller = NoticeController(screen: { screen }, after: { _, _ in })
                controller.show(notice)
                try render([content(of: XCTUnwrap(controller.panel))], size: screen.size, appearance: appearance,
                           to: dir.appendingPathComponent("notice-outcome-\(name)-\(suffix).png"))
            }
        }
    }

    func testRenderTheTextNotice() throws {
        let dir = try directory()
        Glass.usesSystemMaterials = ScreenPhoto.isOn
        defer { Glass.usesSystemMaterials = true }
        let screen = CGRect(x: 0, y: 0, width: 720, height: 200)
        let long = "The meeting moved to Thursday at 10:30, and the notes from last week are in the shared folder with the rest."
        for (suffix, appearance) in Self.appearances {
            for (name, notice) in [("short", .copied("Hello 123", link: nil)), ("long", .copied(long, link: nil)), ("none", .nothingFound),
                                   ("link", .copied("https://example.com/a/page", link: URL(string: "https://example.com/a/page")))] as [(String, TextNotice)] {
                let controller = NoticeController(screen: { screen }, open: { _ in }, after: { _, _ in })
                controller.show(notice)
                let panel = try XCTUnwrap(controller.panel)
                let content = try XCTUnwrap(panel.contentView)
                let frame = panel.frame
                panel.contentView = nil
                content.frame = frame
                try render([content], size: screen.size, appearance: appearance, to: dir.appendingPathComponent("notice-\(name)-\(suffix).png"))
            }
        }
    }

    func testRenderTheAdjustableSelection() async throws {
        let dir = try directory()
        let screen = CGRect(x: 0, y: 0, width: 720, height: 450)
        for (suffix, appearance) in Self.appearances {
            for (name, rect) in [("normal", CGRect(x: 180, y: 130, width: 360, height: 200)), ("edges", screen),
                                 ("small", CGRect(x: 320, y: 200, width: 60, height: 40)), ("smallest", CGRect(x: 360, y: 220, width: 8, height: 8))] {
                let controller = SelectionOverlayController(screens: { [] }, cancelKey: FakeCancelKey())
                let task = Task { await controller.adjust(rect, displayID: 1, screenFrame: screen) }
                await Task.yield()
                let view = SelectionView(screenFrame: screen, displayID: 1, controller: controller)
                try render([view], size: screen.size, appearance: appearance, to: dir.appendingPathComponent("selection-\(name)-\(suffix).png"))
                controller.cancel()
                _ = await task.value
            }
        }
    }
}

/// Stripes from white to black with a little text: whatever is drawn over it
/// has to read on every tone.
private final class Desktop: NSView {
    var isDark = false

    override func draw(_ dirtyRect: NSRect) {
        let tones: [CGFloat] = isDark ? [0.05, 0.12, 0.2, 0.35] : [1, 0.93, 0.8, 0.6]
        for (i, tone) in tones.enumerated() {
            NSColor(white: tone, alpha: 1).setFill()
            NSRect(x: bounds.width * CGFloat(i) / 4, y: 0, width: bounds.width / 4 + 1, height: bounds.height).fill()
        }
        for y in stride(from: CGFloat(20), to: bounds.height, by: 60) {
            ("Quarterly notes and other words on the desktop" as NSString).draw(
                at: NSPoint(x: 24, y: y), withAttributes: [.font: Typography.toolbar, .foregroundColor: NSColor.systemBlue])
        }
    }
}
