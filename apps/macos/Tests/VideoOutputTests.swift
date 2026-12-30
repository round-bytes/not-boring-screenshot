import AVFoundation
import SwiftUI
import XCTest
@testable import NotBoringScreenshot

/// What the video editor's exact size, volume and estimate do.
@MainActor
final class VideoOutputTests: XCTestCase {
    private var folder: URL!
    private let source = CGSize(width: 1836, height: 1844)

    override func setUp() async throws { folder = try makeTempFolder("VideoOutput") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Size

    func testOneSideDecidesTheOther() {
        XCTAssertEqual(ExportOptions().size(for: source), source)
        XCTAssertEqual(ExportOptions(fit: .width(800)).size(for: source), CGSize(width: 800, height: 804), "even sides")
        XCTAssertEqual(ExportOptions(fit: .height(500)).size(for: source), CGSize(width: 498, height: 500))
        XCTAssertEqual(ExportOptions(fit: .width(4000)).size(for: source), source, "never made larger")
        XCTAssertEqual(ExportOptions(fit: .height(4)).size(for: CGSize(width: 1920, height: 1080)).height, 64, "nor too small to write")
        XCTAssertEqual(ExportOptions(fit: .height(720)).size(for: CGSize(width: 1920, height: 1080)), CGSize(width: 1280, height: 720))
    }

    func testTypingASize() {
        let model = VideoStyleModel(hasClicks: false, source: source)
        XCTAssertFalse(model.isCustomFit)
        model.setWidth(800)
        XCTAssertTrue(model.isCustomFit); XCTAssertEqual(model.size, CGSize(width: 800, height: 804))
        model.setHeight(720)
        XCTAssertFalse(model.isCustomFit, "one of the list")
        model.setHeight(1844)
        XCTAssertEqual(model.output.fit, .original); XCTAssertTrue(model.isUnchanged)
        model.style.shape = .square
        XCTAssertEqual(model.size, CGSize(width: 1844, height: 1844), "of the pictures as styled")
    }

    func testTheFieldsFollowTheListAndTheTyping() throws {
        let model = VideoStyleModel(hasClicks: false, source: CGSize(width: 1920, height: 1080))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: VideoOutputView(model: model))
        defer { window.close() }
        func settle() {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        func fields(in view: NSView) -> [NSTextField] { ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap(fields) }
        settle()
        let all = fields(in: try XCTUnwrap(window.contentView))
        let width = try XCTUnwrap(all.first { $0.accessibilityLabel() == "Width" }), height = try XCTUnwrap(all.first { $0.accessibilityLabel() == "Height" })
        XCTAssertEqual([width.stringValue, height.stringValue], ["1920", "1080"])

        window.makeFirstResponder(width)
        model.output.fit = .height(720)
        settle()
        XCTAssertEqual(width.stringValue, "1280", "changed by the list while it has the keyboard")
        window.makeFirstResponder(nil)
        XCTAssertEqual(model.output.fit, .height(720), "leaving it changes nothing")

        window.makeFirstResponder(width)
        let editor = try XCTUnwrap(width.currentEditor())
        editor.selectAll(nil)
        editor.insertText("801")
        settle()
        XCTAssertEqual(width.stringValue, "801", "what is typed stays")
        XCTAssertEqual(height.stringValue, "450", "and the other follows")
        window.makeFirstResponder(nil)
        settle()
        XCTAssertEqual(width.stringValue, "\(Int(model.size.width))", "as it will be written")
    }

    func testTheRecordedVolumeIsEasyToFind() {
        let model = VideoStyleModel(hasClicks: false)
        model.setVolume(1.7)
        XCTAssertEqual(model.output.volume, 1.7)
        model.setVolume(1.02)
        XCTAssertEqual(model.output.volume, 1); XCTAssertTrue(model.isUnchanged)
    }

    func testOneThingIsDoneToTheSoundAtATime() {
        let model = VideoStyleModel(hasClicks: false)
        var told = 0
        model.onOutput = { _ in told += 1 }
        model.setVolume(1.5)
        XCTAssertEqual(model.sound, .volume, "moving the slider chooses it"); XCTAssertEqual(model.output.volume, 1.5)
        model.sound = .mono
        XCTAssertTrue(model.output.isMono); XCTAssertEqual(model.output.volume, 1)
        model.sound = .mute
        XCTAssertTrue(model.isMuted); XCTAssertEqual(model.output, ExportOptions()); XCTAssertFalse(model.isUnchanged)
        model.sound = .volume
        XCTAssertEqual(model.output.volume, 1.5, "where the slider still stands")
        model.sound = .unchanged
        XCTAssertTrue(model.isUnchanged); XCTAssertEqual(told, 5, "muting too is told")
    }

    func testOnlySmallerSizesAreOffered() {
        XCTAssertEqual(VideoStyleModel(hasClicks: false, source: source).offeredHeights, [1080, 720, 480])
        XCTAssertEqual(VideoStyleModel(hasClicks: false, source: CGSize(width: 1920, height: 1080)).offeredHeights, [720, 480])
        XCTAssertEqual(VideoStyleModel(hasClicks: false, source: CGSize(width: 320, height: 180)).offeredHeights, [])
    }

    func testBetterQualityIsNeverSmaller() {
        let all = ExportOptions.Quality.allCases
        XCTAssertEqual(all.map(\.rate), all.map(\.rate).sorted()); XCTAssertEqual(all.map(\.share), all.map(\.share).sorted())
        XCTAssertEqual(all.last, ExportOptions().quality, "the recording as it is")
        XCTAssertEqual(Set(all.map(\.title)).count, all.count)
    }

    // MARK: Written

    private func film(level: Float = 0.2) async throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        try await TestMedia.film(to: url, (0..<20).map { (Double($0) / 10, $0.isMultiple(of: 2) ? .warm : .cool) }, seconds: 2, sounds: [.computer: [(0, level)]])
        return url
    }

    private func export(_ movie: URL, _ options: ExportOptions) async throws -> URL {
        let made = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        try await MovieExporter.export(movie, range: CMTimeRange(start: .zero, duration: CMTime(value: 2, timescale: 1)), muteAudio: false, to: made, options: options)
        return made
    }

    private func loudest(_ movie: URL) async throws -> Float {
        let sound = try await TestMedia.sound(of: movie)
        return try XCTUnwrap(sound.first?.first).map(abs).max() ?? 0
    }

    func testATypedSizeIsWritten() async throws {
        let made = try await export(try await film(), ExportOptions(fit: .width(202)))
        let track = try await AVURLAsset(url: made).loadTracks(withMediaType: .video).first
        let size = try await XCTUnwrap(track).load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 202, height: 114))
    }

    func testTwiceTheVolumeIsTwiceAsLoud() async throws {
        let movie = try await film()
        let before = try await loudest(movie), after = try await loudest(try await export(movie, ExportOptions(volume: 2)))
        XCTAssertEqual(before, 0.2, accuracy: 0.03)
        XCTAssertEqual(after, 0.4, accuracy: 0.05)
    }

    func testTooLoudIsCutOffNotTurnedRound() async throws {
        let after = try await loudest(try await export(try await film(level: 0.8), ExportOptions(volume: 2)))
        XCTAssertGreaterThan(after, 0.9)
        XCTAssertLessThan(after, 1.4)
    }

    // MARK: Estimate

    func testTheEstimateFollowsWhatIsChosen() {
        let estimate = SizeEstimate(fileSize: 10_000_000, duration: 10, soundRate: 160_000)
        func bytes(_ seconds: Double = 10, scale: Double = 1, with options: ExportOptions = ExportOptions(), muted: Bool = false) -> Int64 {
            estimate.bytes(seconds: seconds, scale: scale, options: options, isMuted: muted)
        }
        XCTAssertEqual(bytes(), 10_000_000, "as it is")
        XCTAssertEqual(bytes(5), 5_000_000)
        XCTAssertEqual(bytes(muted: true), 9_800_000)
        XCTAssertLessThan(bytes(scale: 0.5, with: ExportOptions(fit: .width(500))), bytes())
        XCTAssertLessThan(bytes(with: ExportOptions(quality: .low)), bytes(with: ExportOptions(quality: .medium)))
        XCTAssertEqual(bytes(with: ExportOptions(isMono: true)), 9_920_000)
        XCTAssertEqual(SizeEstimate(fileSize: 0, duration: 0, soundRate: 5).bytes(seconds: 1, scale: 1, options: ExportOptions(), isMuted: false), 0)
    }

    func testTheWindowShowsTheEstimate() async throws {
        let movie = try await film()
        let capture = Capture(id: UUID(), fileURL: movie, pixelSize: CGSize(width: 320, height: 180), scale: 1, kind: .recording, screenRect: nil,
                              displayID: 1, createdAt: Date(), media: .video, duration: 2)
        let controller = try await TrimWindowController(capture: capture, host: nil, screens: [CGRect(x: 0, y: 0, width: 900, height: 640)])
        defer { controller.close() }
        let whole = controller.bottomBar.statusText
        XCTAssertTrue(whole.hasPrefix("Estimated file size: ~"), whole)
        controller.trim(.end, to: 0.5)
        XCTAssertNotEqual(controller.bottomBar.statusText, whole)
        let trimmed = controller.bottomBar.statusText
        controller.styleModel.output.quality = .low
        XCTAssertNotEqual(controller.bottomBar.statusText, trimmed)
    }

    /// How near the estimate comes, with a movie of one's own.
    func testMeasureTheEstimate() async throws {
        guard let path = ProcessInfo.processInfo.environment["NBS_ESTIMATE_MOVIE"] else { throw XCTSkip("NBS_ESTIMATE_MOVIE is not set") }
        // As the app itself would have recorded it.
        let own = folder.appendingPathComponent("own.mp4"), asset = AVURLAsset(url: URL(fileURLWithPath: path))
        let length = CMTimeMinimum(try await asset.load(.duration), CMTime(value: 12, timescale: 1)), range = CMTimeRange(start: .zero, duration: length)
        let track = try await asset.loadTracks(withMediaType: .video).first
        let size = try await XCTUnwrap(track).load(.naturalSize)
        try await MovieExporter.export(asset.url, range: range, muteAudio: false, to: own, options: ExportOptions(fit: .width(Int(size.width) - 2)))
        let estimate = try await SizeEstimate.read(AVURLAsset(url: own), duration: length.seconds)
        for quality in ExportOptions.Quality.allCases {
            for scale in [1, 0.6, 0.3] {
                let options = ExportOptions(quality: quality, fit: scale == 1 ? .original : .width(Int(size.width * scale)))
                let made = folder.appendingPathComponent("\(UUID().uuidString).mp4")
                try await MovieExporter.export(own, range: range, muteAudio: false, to: made, options: options)
                let real = try XCTUnwrap(try made.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                print("ESTIMATE", quality, scale, "said", estimate.bytes(seconds: length.seconds, scale: scale, options: options, isMuted: false), "is", real)
            }
        }
        print("ESTIMATE own", Int(estimate.pictures * length.seconds), size)
    }
}
