import AVFoundation
import XCTest
@testable import NotBoringScreenshot

@MainActor
private final class FakeTrimHost: TrimHost {
    var opened = 0, closed = 0
    var trimmed: [Capture] = [], errors: [String] = [], placed: [(file: Data, at: URL)] = []
    var destination: URL?
    func regularWindowDidOpen() { opened += 1 }
    func regularWindowDidClose() { closed += 1 }
    func movieDidTrim(_ capture: Capture) { trimmed.append(capture) }
    func chooseDestination(for capture: Capture) -> URL? { destination }
    func put(_ capture: Capture, at destination: URL) throws { placed.append((try Data(contentsOf: capture.fileURL), destination)) }
    func showError(_ message: String) { errors.append(message) }
}

/// The Trim window, on a movie of 3 s: warm, cool, grey.
@MainActor
final class TrimWindowTests: XCTestCase {
    private var folder: URL!
    private var movie: Capture!
    private var host: FakeTrimHost!
    private var window: TrimWindowController!

    override func setUp() async throws {
        folder = try makeTempFolder("TrimWindow")
        host = FakeTrimHost()
        movie = try await capture()
        window = try await open(movie)
    }

    override func tearDown() async throws {
        window.discard()
        await window.finish()
        window = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func capture(sound: Bool = false) async throws -> Capture {
        let id = UUID(), url = folder.appendingPathComponent("\(id.uuidString).mp4")
        try await TestMedia.film(to: url, (0..<30).map { (Double($0) / 10, $0 < 10 ? .warm : $0 < 20 ? .cool : .grey) }, seconds: 3,
                                 sounds: sound ? [.computer: [(0, 0.5)]] : [:])
        return Capture(id: id, fileURL: url, pixelSize: CGSize(width: 320, height: 180), scale: 1, kind: .recording, screenRect: nil, displayID: 1,
                       createdAt: Date(timeIntervalSince1970: 1000), savedURL: folder.appendingPathComponent("Saved.mp4"), media: .video, duration: 3)
    }

    private func open(_ capture: Capture) async throws -> TrimWindowController {
        let window = try await TrimWindowController(capture: capture, host: host, screens: [CGRect(x: 0, y: 0, width: 1440, height: 875)])
        window.show()
        return window
    }

    private func duration(_ url: URL) async throws -> Double { try await AVURLAsset(url: url).load(.duration).seconds }
    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    private func untilPlayed(_ condition: @MainActor () -> Bool, _ message: String, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), message, file: file, line: line)
    }

    // MARK: Done

    func testDoneReplacesTheRecording() async throws {
        var done: Capture?, closed = false
        window.onDone = { done = $0 }; window.onClose = { closed = true }
        window.trim(.start, to: 1); window.trim(.end, to: 2)
        window.done(nil)
        XCTAssertTrue(window.isExporting); XCTAssertNil(done)
        await window.finish()
        let length = try await duration(movie.fileURL)
        XCTAssertEqual(length, 1, accuracy: 0.05)
        try TestMedia.assertTone(PosterFrame.image(for: movie.fileURL, media: .video), .cool, within: 12)
        let trimmed = try XCTUnwrap(done)
        XCTAssertEqual(try XCTUnwrap(trimmed.duration), 1, accuracy: 0.05)
        XCTAssertEqual(trimmed.fileURL, movie.fileURL); XCTAssertEqual(trimmed.pixelSize, movie.pixelSize); XCTAssertEqual(trimmed.media, .video)
        XCTAssertNil(trimmed.savedURL); XCTAssertEqual(trimmed.staleSavedURL, movie.savedURL)
        XCTAssertEqual(host.trimmed, [trimmed]); XCTAssertTrue(closed); XCTAssertEqual(host.errors, [])
        XCTAssertEqual(files, [movie.fileURL.lastPathComponent], "nothing left behind")
        XCTAssertEqual([host.opened, host.closed], [1, 1])
    }

    func testDoneWithNothingChangedLeavesTheFile() async throws {
        let before = try Data(contentsOf: movie.fileURL)
        var done: Capture?
        window.onDone = { done = $0 }
        window.export = { _, _, _, _, _ in XCTFail("nothing to write") }
        window.done(nil)
        await window.finish()
        XCTAssertEqual(done, movie); XCTAssertEqual(host.trimmed, []); XCTAssertEqual(try Data(contentsOf: movie.fileURL), before)
        XCTAssertEqual(host.closed, 1)
    }

    func testAFailureLeavesTheRecording() async throws {
        let before = try Data(contentsOf: movie.fileURL)
        window.export = { _, _, _, _, _ in throw CaptureError.failed("The disk is full.") }
        window.onDone = { _ in XCTFail("not done") }
        window.trim(.end, to: 2)
        window.done(nil)
        await window.finish()
        XCTAssertEqual(host.errors.count, 1); XCTAssertTrue(host.errors[0].contains("The disk is full."))
        XCTAssertFalse(window.isExporting); XCTAssertEqual(host.closed, 0, "it stays open")
        XCTAssertEqual(try Data(contentsOf: movie.fileURL), before); XCTAssertEqual(host.trimmed, [])
    }

    func testCancelStopsTheWriting() async throws {
        let before = try Data(contentsOf: movie.fileURL)
        window.export = { _, _, _, _, progress in
            progress(0.42)
            try await Task.sleep(for: .seconds(20))
        }
        window.trim(.end, to: 2)
        window.done(nil)
        await untilPlayed({ self.window.bottomBar.statusText == "Trimming… 42%" }, "says how far it is")
        XCTAssertFalse(window.bottomBar.cancelButton.isHidden); XCTAssertTrue(window.bottomBar.doneButton.isHidden); XCTAssertTrue(window.styleModel.isWriting)
        XCTAssertFalse(window.windowShouldClose(window.window!)); XCTAssertFalse(window.strip.isEnabled)
        window.bottomBar.cancelButton.performClick()
        await window.finish()
        XCTAssertFalse(window.isExporting); XCTAssertEqual(host.errors, []); XCTAssertEqual(host.closed, 0)
        XCTAssertFalse(window.styleModel.isWriting); XCTAssertFalse(window.bottomBar.doneButton.isHidden); XCTAssertTrue(window.strip.isEnabled)
        XCTAssertEqual(try Data(contentsOf: movie.fileURL), before); XCTAssertEqual(files, [movie.fileURL.lastPathComponent])
    }

    /// The capture was deleted, from its card say.
    func testDiscardingClosesAndWritesNothing() async throws {
        window.export = { _, _, _, out, _ in
            try? await Task.sleep(for: .milliseconds(50))   // does not notice
            try Data("late".utf8).write(to: out)
        }
        window.trim(.end, to: 2)
        window.done(nil)
        try FileManager.default.removeItem(at: movie.fileURL)
        window.discard()
        await window.finish()
        XCTAssertEqual(host.closed, 1); XCTAssertEqual(host.trimmed, []); XCTAssertEqual(host.errors, []); XCTAssertEqual(files, [])
    }

    func testASaveMeanwhileIsKnown() async throws {
        let saved = folder.appendingPathComponent("Later.mp4")
        window.captureWasSaved(movie.saved(at: saved))
        window.trim(.end, to: 2)
        window.done(nil)
        await window.finish()
        XCTAssertEqual(host.trimmed.first?.staleSavedURL, saved)
    }

    // MARK: Save As

    func testSaveAsWritesACopyAndLeavesTheRecording() async throws {
        let before = try Data(contentsOf: movie.fileURL)
        window.trim(.end, to: 1)
        window.saveCaptureAs(nil)
        XCTAssertFalse(window.isExporting, "called off")
        host.destination = folder.appendingPathComponent("Short.mp4")
        window.saveCaptureAs(nil)
        XCTAssertTrue(window.isExporting)
        await window.finish()
        let placed = try XCTUnwrap(host.placed.first), copy = folder.appendingPathComponent("copy.mp4")
        XCTAssertEqual(placed.at, host.destination)
        try placed.file.write(to: copy)
        let length = try await duration(copy)
        XCTAssertEqual(length, 1, accuracy: 0.05)
        XCTAssertEqual(try Data(contentsOf: movie.fileURL), before); XCTAssertEqual(window.capture, movie); XCTAssertEqual(host.trimmed, [])
        XCTAssertEqual(host.closed, 0, "it stays open"); XCTAssertEqual(files, [movie.fileURL.lastPathComponent, "copy.mp4"].sorted())
    }

    // MARK: Sound

    func testCancelClosesTheWindowWhileNothingIsWritten() async throws {
        let before = try Data(contentsOf: movie.fileURL)
        window.trim(.end, to: 2)
        window.bottomBar.cancelButton.performClick()
        XCTAssertEqual(host.closed, 1); XCTAssertEqual(host.trimmed, []); XCTAssertEqual(try Data(contentsOf: movie.fileURL), before)
    }

    func testMuteDropsTheSound() async throws {
        XCTAssertFalse(window.styleModel.hasSound)
        movie = try await capture(sound: true)
        window.discard()
        window = try await open(movie)
        XCTAssertTrue(window.styleModel.hasSound); XCTAssertFalse(window.isMuted)
        window.styleModel.sound = .mute
        XCTAssertTrue(window.isMuted); XCTAssertTrue(window.playback.player.isMuted)
        window.done(nil)
        await window.finish()
        let sounds = try await AVURLAsset(url: movie.fileURL).loadTracks(withMediaType: .audio), length = try await duration(movie.fileURL)
        XCTAssertEqual(sounds.count, 0); XCTAssertEqual(length, 3, accuracy: 0.05); XCTAssertEqual(host.trimmed.count, 1)
    }

    // MARK: Looking at it

    func testTheEndsShowTheirPictures() async throws {
        window.trim(.start, to: 1.2)
        XCTAssertEqual(window.strip.playhead, 1.2); XCTAssertEqual(window.topBar.timeText, "0:01.8 of 0:03.0")
        await untilPlayed({ abs(self.window.playback.player.currentTime().seconds - 1.2) < 0.02 }, "the start")
        window.trim(.end, to: 2.4)
        XCTAssertEqual(window.strip.playhead, 2.4)
        await untilPlayed({ (2.3..<2.4).contains(self.window.playback.player.currentTime().seconds) }, "the last picture that is kept")
        window.scrub(to: 0)
        XCTAssertEqual(window.strip.playhead, 1.2, "not where it was cut")
        XCTAssertEqual(window.strip.range, window.range)
    }

    func testPlayingStaysInTheRange() async throws {
        window.trim(.start, to: 1); window.trim(.end, to: 1.3)
        window.togglePlay()
        XCTAssertTrue(window.playback.isPlaying); XCTAssertEqual(window.bottomBar.playButton.body.accessibilityLabel(), "Pause")
        await untilPlayed({ !self.window.playback.isPlaying }, "stops at the end")
        XCTAssertEqual(window.strip.playhead, 1.3, accuracy: 0.001); XCTAssertEqual(window.bottomBar.playButton.body.accessibilityLabel(), "Play")
        // Again from the start.
        window.togglePlay()
        XCTAssertTrue(window.playback.isPlaying); XCTAssertEqual(window.strip.playhead, 1, accuracy: 0.2)
        window.togglePlay()
        XCTAssertFalse(window.playback.isPlaying)
    }

    func testKeys() throws {
        func press(_ characters: String, _ code: UInt16) throws {
            window.strip.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                                     context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                                                     isARepeat: false, keyCode: code)))
        }
        XCTAssertTrue(window.window?.firstResponder === window.strip)
        try press(" ", 49)
        XCTAssertTrue(window.playback.isPlaying)
        try press(" ", 49)
        XCTAssertFalse(window.playback.isPlaying)
        window.scrub(to: 1)
        try press("\u{F703}", 124)
        XCTAssertEqual(window.strip.playhead, 1 + TrimWindowController.step, accuracy: 0.0001)
        try press("\u{F702}", 123); try press("\u{F702}", 123)
        XCTAssertEqual(window.strip.playhead, 1 - TrimWindowController.step, accuracy: 0.0001)
        try press("\u{1B}", 53)
        XCTAssertEqual(host.closed, 1); XCTAssertEqual(host.trimmed, [])
    }

    func testDraggingTheEnds() throws {
        let strip = window.strip, layout = strip.geometry
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: strip.convert(CGPoint(x: x, y: 20), to: nil), modifierFlags: [], timestamp: 0,
                                             windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        // Held where it was taken: it does not jump to the pointer.
        strip.mouseDown(with: try mouse(.leftMouseDown, layout.x(of: 0) - 4))
        XCTAssertTrue(window.range.isWhole)
        strip.mouseDragged(with: try mouse(.leftMouseDragged, layout.x(of: 1) - 4))
        strip.mouseUp(with: try mouse(.leftMouseUp, layout.x(of: 1) - 4))
        XCTAssertEqual(window.range.start, 1, accuracy: 0.01)
        strip.mouseDown(with: try mouse(.leftMouseDown, layout.x(of: 2)))
        XCTAssertEqual(strip.playhead, 2, accuracy: 0.01)
        strip.mouseDragged(with: try mouse(.leftMouseDragged, layout.x(of: 2.5)))
        strip.mouseUp(with: try mouse(.leftMouseUp, layout.x(of: 2.5)))
        XCTAssertEqual(strip.playhead, 2.5, accuracy: 0.01); XCTAssertEqual(window.range.end, 3)
        strip.isEnabled = false
        strip.mouseDown(with: try mouse(.leftMouseDown, layout.x(of: 1.5)))
        XCTAssertEqual(strip.playhead, 2.5, accuracy: 0.01)
    }

    func testTheStripShowsTheMovie() async throws {
        await untilPlayed({ self.window.strip.pictures.count > 3 && self.window.strip.pictures.allSatisfy { $0 != nil } }, "has all its pictures")
        let pictures = window.strip.pictures.compactMap { $0 }
        try TestMedia.assertTone(try XCTUnwrap(pictures.first), .warm, within: 12); try TestMedia.assertTone(try XCTUnwrap(pictures.last), .grey, within: 14)
    }

    func testTheEndsCanBeMovedWithVoiceOver() throws {
        let ends = try XCTUnwrap(window.strip.accessibilityChildren() as? [NSAccessibilityElement])
        XCTAssertEqual(ends.map { $0.accessibilityLabel() }, ["Start", "End"]); XCTAssertEqual(ends.map { $0.accessibilityRole() }, [.slider, .slider])
        XCTAssertEqual(ends.map { $0.accessibilityValue() as? String }, ["0:00.0", "0:03.0"])
        XCTAssertTrue(ends[0].accessibilityPerformIncrement()); XCTAssertTrue(ends[1].accessibilityPerformDecrement())
        XCTAssertEqual(window.range.start, 0.1, accuracy: 0.001); XCTAssertEqual(window.range.end, 2.9, accuracy: 0.001)
    }

    func testAFileThatCannotBeReadIsAnError() async throws {
        let broken = folder.appendingPathComponent("broken.mp4")
        try Data("no movie".utf8).write(to: broken)
        var capture = movie!
        capture.fileURL = broken
        do { _ = try await TrimWindowController(capture: capture, host: host); XCTFail("no error") } catch {}
    }
}
