import AppKit
import AVFoundation
import XCTest
@testable import NotBoringScreenshot

/// The video editor used from beginning to end on the real screen, on a
/// made-up recording, and what it writes checked. With NBS_LIVE_DIR the
/// window is filmed meanwhile, and nothing else on the screen is.
@MainActor
final class VideoEditorFilmTests: XCTestCase {
    private final class Host: TrimHost {
        var destination: URL?, trimmed: [Capture] = [], errors: [String] = []
        func regularWindowDidOpen() {}
        func regularWindowDidClose() {}
        func movieDidTrim(_ capture: Capture) { trimmed.append(capture) }
        func chooseDestination(for capture: Capture) -> URL? { destination }
        func put(_ capture: Capture, at destination: URL) throws { try FileManager.default.copyItem(at: capture.fileURL, to: destination) }
        func showError(_ message: String) { errors.append(message) }
    }

    private static let seconds = 12.0, size = CGSize(width: 1280, height: 720)
    private static let clicks = [(3.0, CGPoint(x: 0.27, y: 0.55)), (7.0, CGPoint(x: 0.73, y: 0.4))]
    private var folder: URL!
    private var editor: TrimWindowController!
    private var caption: NSTextField!
    private var pointer: NSWindow!

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["NBS_LIVE_DIR"] != nil else { throw XCTSkip("NBS_LIVE_DIR is not set") }
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("no screen recording permission") }
        folder = try makeTempFolder("VideoEditorFilm")
    }

    override func tearDown() async throws { if let folder { try? FileManager.default.removeItem(at: folder) } }

    func testTheVideoEditorFromBeginningToEnd() async throws {
        let out = URL(fileURLWithPath: try XCTUnwrap(ProcessInfo.processInfo.environment["NBS_LIVE_DIR"]))
        let movie = folder.appendingPathComponent("demo.mp4"), host = Host()
        try await makeRecording(movie)
        let capture = Capture(id: UUID(), fileURL: movie, pixelSize: Self.size, scale: 2, kind: .recording, screenRect: nil, displayID: 1, createdAt: Date(),
                              media: .video, duration: Self.seconds)
        let screen = try XCTUnwrap(NSScreen.screens.first), id = try XCTUnwrap(screen.displayID)
        let stage = CGRect(x: screen.visibleFrame.midX - 530, y: screen.visibleFrame.midY - 400, width: 1060, height: 800).intersection(screen.visibleFrame).integral
        editor = try await TrimWindowController(capture: capture, host: host, screens: [stage])
        let window = try XCTUnwrap(editor.window)
        window.appearance = NSAppearance(named: .darkAqua)
        window.setFrame(CGRect(x: stage.minX + 30, y: stage.minY + 70, width: stage.width - 60, height: stage.height - 90), display: true)
        let backdrop = makeBackdrop(stage)
        pointer = makePointer(at: CGPoint(x: stage.midX, y: stage.minY + 90))
        NSApp.activate(ignoringOtherApps: true)
        backdrop.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        pointer.orderFrontRegardless()
        defer { [backdrop, pointer!].forEach { $0.close() } }
        for _ in 0..<400 where !editor.strip.pictures.allSatisfy({ $0 != nil }) { try await rest(0.005) }
        let area = CGRect(x: stage.minX - screen.frame.minX, y: screen.frame.maxY - stage.maxY, width: stage.width, height: stage.height)
        let film = try await ScreenFilm(ofOurWindowsIn: area, on: id, to: out.appendingPathComponent("video-editor.mp4"))

        try await usePlayAndTrim()
        try await usePictures()
        try await useSound()
        try await useStyleAndZoom()

        // Save As: a copy, and the recording stays whole.
        let copy = folder.appendingPathComponent("copy.mp4")
        host.destination = copy
        say("Save As… writes a copy. The recording stays whole.")
        try await press(editor.bottomBar.saveAsButton)
        await editor.finish()
        try await rest(1)
        try await check(copy, seconds: editor.range.length, height: 720)
        let whole = try await AVURLAsset(url: movie).load(.duration).seconds
        XCTAssertEqual(whole, Self.seconds, accuracy: 0.1)

        // Done: the recording itself.
        let kept = editor.range.length
        say("Done puts the edited video in place of the recording.")
        try await rest(1.2)
        try await press(editor.bottomBar.doneButton)
        await editor.finish()
        say("Saved.")
        try await rest(1.5)
        try await film.end()
        XCTAssertEqual(host.errors, []); XCTAssertEqual(host.trimmed.count, 1); XCTAssertFalse(window.isVisible)
        try await check(movie, seconds: kept, height: 720)
    }

    // MARK: The parts

    private func usePlayAndTrim() async throws {
        say("The recording opens. Play and pause.")
        try await rest(1.5)
        try await press(editor.bottomBar.playButton)
        try await rest(2.5)
        XCTAssertGreaterThan(editor.strip.playhead, 1.5, "it plays")
        try await press(editor.bottomBar.playButton)
        XCTAssertFalse(editor.playback.isPlaying)

        say("Drag the yellow ends to choose what to keep.")
        try await dragEnd(.start, to: 1.5)
        try await dragEnd(.end, to: 10)
        XCTAssertEqual(editor.range.start, 1.5, accuracy: 0.05); XCTAssertEqual(editor.range.end, 10, accuracy: 0.05)
        XCTAssertEqual(editor.topBar.timeText, "0:08.5 of 0:12.0")
        try await rest(1)
    }

    private func usePictures() async throws {
        let model = editor.styleModel, whole = editor.bottomBar.statusText
        say("Video quality: the estimated file size follows.")
        try await glide(to: settings(0.38, 0.8))
        for quality in ExportOptions.Quality.allCases.reversed() {
            model.output.quality = quality
            try await rest(0.4)
        }
        XCTAssertNotEqual(editor.bottomBar.statusText, whole)
        model.output.quality = .high
        try await rest(0.8)

        say("Dimensions: type a width, and the height follows.")
        try await glide(to: settings(0.17, 0.41))
        for width in [96, 960] {
            model.setWidth(width)
            try await rest(0.6)
        }
        XCTAssertEqual(model.size, CGSize(width: 960, height: 540)); XCTAssertTrue(model.isCustomFit)
        try await rest(0.8)
        model.output.fit = .original
        try await rest(0.8)
    }

    private func useSound() async throws {
        let model = editor.styleModel, player = editor.playback.player
        say("Audio: mono, mute, or change the volume up to 200%.")
        try await glide(to: settings(0.68, 0.66))
        model.sound = .mono
        try await rest(0.8)
        model.sound = .mute
        XCTAssertTrue(player.isMuted)
        try await rest(0.8)
        try await glide(to: settings(0.82, 0.3))
        for step in 0...15 {
            model.setVolume(1 + Double(step) / 20)
            try await rest(0.05)
        }
        XCTAssertFalse(player.isMuted); XCTAssertEqual(model.sound, .volume); XCTAssertEqual(model.output.volume, 1.75, accuracy: 0.001)
        try await rest(1)
        model.sound = .mono
        try await rest(0.6)
    }

    private func useStyleAndZoom() async throws {
        let model = editor.styleModel
        say("Style: our own extras. Background, spacing, and zoom in on clicks.")
        try await press(editor.bottomBar.styleButton)
        try await rest(1)
        model.style.backdrop = .ocean
        try await rest(1.2)
        for step in 0...10 {
            model.style.padding = VideoStyle.paddings.lowerBound + (VideoStyle.paddings.upperBound - VideoStyle.paddings.lowerBound) * Double(step) / 20
            try await rest(0.06)
        }
        model.zoomsOnClicks = true
        try await rest(1)
        XCTAssertEqual(model.zooms.count, 2)
        editor.bottomBar.styleButton.onPress?()
        try await rest(0.5)

        say("Play again: the background and the zooms are in the video.")
        editor.scrub(to: 2)
        try await press(editor.bottomBar.playButton)
        try await rest(6.5)
        if editor.playback.isPlaying { try await press(editor.bottomBar.playButton) }
    }

    // MARK: What is written

    private func check(_ movie: URL, seconds: Double, height: CGFloat, file: StaticString = #filePath, line: UInt = #line) async throws {
        let asset = AVURLAsset(url: movie), length = try await asset.load(.duration).seconds
        XCTAssertEqual(length, seconds, accuracy: 0.1, file: file, line: line)
        let pictures = try await asset.loadTracks(withMediaType: .video)
        let size = try await XCTUnwrap(pictures.first, file: file, line: line).load(.naturalSize)
        XCTAssertEqual(size.height, height, accuracy: 2, file: file, line: line)
        let sounds = try await TestMedia.sound(of: movie)
        XCTAssertEqual(sounds.map(\.count), [1], "one track with one channel", file: file, line: line)
    }

    // MARK: A hand

    private func say(_ words: String) { caption.stringValue = words }
    private func rest(_ seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }

    private func middle(of view: NSView) -> CGPoint {
        let rect = view.window?.convertToScreen(view.convert(view.bounds, to: nil)) ?? .zero
        return CGPoint(x: rect.midX, y: rect.midY)
    }

    /// A place in the settings under the strip, both 0 to 1 from the lower left.
    private func settings(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let frame = editor.window?.frame ?? .zero
        return CGPoint(x: frame.minX + frame.width * x, y: frame.minY + ChromeDrawing.trimFooterHeight + VideoOutputView.height * y)
    }

    /// The drawn pointer; the user's own stays theirs.
    private func glide(to place: CGPoint) async throws {
        let from = pointer.frame.origin, to = CGPoint(x: place.x, y: place.y - pointer.frame.height)
        for step in 1...20 {
            let part = CGFloat(step) / 20, eased = part * part * (3 - 2 * part)
            pointer.setFrameOrigin(CGPoint(x: from.x + (to.x - from.x) * eased, y: from.y + (to.y - from.y) * eased))
            try await rest(0.016)
        }
    }

    private func press(_ button: PillButton) async throws {
        try await glide(to: middle(of: button))
        try await rest(0.2)
        button.performClick()
    }

    /// The end is dragged with the events a mouse would send.
    private func dragEnd(_ edge: TrimRange.Edge, to time: TimeInterval) async throws {
        let strip = editor.strip, window = try XCTUnwrap(editor.window)
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            let place = strip.convert(CGPoint(x: x, y: strip.bounds.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let shown = window.convertPoint(toScreen: place)
            pointer.setFrameOrigin(CGPoint(x: shown.x, y: shown.y - pointer.frame.height))
            window.sendEvent(event)
        }
        let from = strip.geometry.handle(edge, of: strip.range).midX, way = strip.geometry.x(of: time) - strip.geometry.x(of: strip.range[edge])
        try await glide(to: window.convertPoint(toScreen: strip.convert(CGPoint(x: from, y: strip.bounds.midY), to: nil)))
        try send(.leftMouseDown, from)
        for step in 1...40 {
            try send(.leftMouseDragged, from + way * CGFloat(step) / 40)
            try await rest(0.03)
        }
        try send(.leftMouseUp, from + way)
        try await rest(0.5)
    }

    // MARK: The stage

    private func panel(_ frame: CGRect, level: NSWindow.Level) -> NSWindow {
        let panel = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.level = level
        return panel
    }

    private func makeBackdrop(_ frame: CGRect) -> NSWindow {
        let window = panel(frame, level: .normal)
        window.backgroundColor = NSColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 1)
        caption = NSTextField(labelWithString: "")
        caption.font = .systemFont(ofSize: 20, weight: .medium)
        caption.textColor = .white
        caption.alignment = .center
        caption.frame = CGRect(x: 0, y: 20, width: frame.width, height: 30)
        window.contentView?.addSubview(caption)
        return window
    }

    private func makePointer(at place: CGPoint) -> NSWindow {
        let arrow = NSCursor.arrow, view = NSImageView(image: arrow.image), size = arrow.image.size
        let window = panel(CGRect(origin: CGPoint(x: place.x, y: place.y - size.height), size: size), level: .screenSaver)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = view
        return window
    }

    // MARK: The recording

    /// A made-up page with two buttons the pointer goes to and clicks, a
    /// clock, and a quiet tone in stereo.
    private func makeRecording(_ url: URL) async throws {
        let clock = TestClock(100)
        let writer = try MovieWriter(url: url, size: Self.size, fps: 30, sounds: [.computer], now: { clock.now })
        var track = ClickTrack(pointsWide: Self.size.width / 2)
        track.clicks = Self.clicks.map { .init(time: $0.0, x: $0.1.x, y: $0.1.y) }
        for frame in 0..<Int(Self.seconds * 30) {
            for _ in 0..<3000 where !writer.isReady { try await rest(0.001) }
            let time = Double(frame) / 30, spot = Self.pointer(at: time)
            track.pointer.append(.init(time: time, x: spot.x, y: spot.y))
            writer.append(video: try TestMedia.frame(try page(at: time, pointer: spot), at: clock.now))
            let tone = (0..<1600).map { Float(sin(Double(frame * 1600 + $0) / 48000 * 2 * .pi * 330)) * 0.03 }
            writer.append(audio: try TestMedia.sound(at: clock.now, channels: [tone, tone]), from: .computer)
            clock.advance(1.0 / 30)
        }
        _ = try await writer.finish()
        track.write(beside: url)
    }

    private static func pointer(at time: Double) -> CGPoint {
        let stops = [(0.0, CGPoint(x: 0.5, y: 0.1)), (1.0, CGPoint(x: 0.5, y: 0.1)), (2.6, clicks[0].1), (4.5, clicks[0].1), (6.6, clicks[1].1), (12.0, clicks[1].1)]
        guard let next = stops.firstIndex(where: { $0.0 > time }), next > 0 else { return stops[time > 1 ? stops.count - 1 : 0].1 }
        let (a, b) = (stops[next - 1], stops[next]), part = (time - a.0) / (b.0 - a.0), eased = part * part * (3 - 2 * part)
        return CGPoint(x: a.1.x + (b.1.x - a.1.x) * eased, y: a.1.y + (b.1.y - a.1.y) * eased)
    }

    private func page(at time: Double, pointer spot: CGPoint) throws -> CVPixelBuffer {
        let buffer = try TestMedia.pixelBuffer(width: Int(Self.size.width), height: Int(Self.size.height))
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let context = try XCTUnwrap(CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(Self.size.width), height: Int(Self.size.height), bitsPerComponent: 8,
                                              bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = before }
        func box(_ rect: CGRect, _ color: NSColor, radius: CGFloat = 24) {
            color.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
        func words(_ text: String, _ size: CGFloat, _ color: NSColor, at place: CGPoint, weight: NSFont.Weight = .bold) {
            NSAttributedString(string: text, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: color]).draw(at: place)
        }
        box(CGRect(origin: .zero, size: Self.size), NSColor(srgbRed: 0.95, green: 0.96, blue: 0.98, alpha: 1), radius: 0)
        words("Demo recording", 54, .black, at: CGPoint(x: 80, y: 600))
        words(String(format: "%04.1f s", time), 54, .gray, at: CGPoint(x: 1000, y: 600))
        let colors = [NSColor.systemGreen, .systemOrange]
        for (index, click) in Self.clicks.enumerated() {
            let middle = CGPoint(x: click.1.x * Self.size.width, y: click.1.y * Self.size.height)
            box(CGRect(x: middle.x - 180, y: middle.y - 90, width: 360, height: 180), time >= click.0 ? colors[index] : .systemBlue)
            words(time >= click.0 ? "Clicked" : "Button \(index + 1)", 44, .white, at: CGPoint(x: middle.x - 100, y: middle.y - 24))
        }
        box(CGRect(x: 80, y: 60, width: 1120 * time / Self.seconds, height: 20), .systemPurple, radius: 10)
        let arrow = NSCursor.arrow, place = CGPoint(x: spot.x * Self.size.width, y: spot.y * Self.size.height), scale = 2.0
        arrow.image.draw(in: CGRect(x: place.x - arrow.hotSpot.x * scale, y: place.y - (arrow.image.size.height - arrow.hotSpot.y) * scale,
                                    width: arrow.image.size.width * scale, height: arrow.image.size.height * scale))
        return buffer
    }
}
