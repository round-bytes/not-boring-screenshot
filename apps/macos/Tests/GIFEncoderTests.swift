import AVFoundation
import ImageIO
import os
import XCTest
@testable import NotBoringScreenshot

final class GIFEncoderTests: XCTestCase {
    private var folder: URL!
    private var movie: URL { folder.appendingPathComponent("a.mp4") }
    private var gif: URL { folder.appendingPathComponent("a.gif") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("nbs-gif-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private struct Shown {
        let size: CGSize, frames: [CGImage], delays: [Double], loops: Int?
        var length: Double { delays.reduce(0, +) }
    }

    private func read(_ url: URL) throws -> Shown {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        func gif(_ properties: CFDictionary?) -> [CFString: Any] { (properties as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any] ?? [:] }
        let indices = 0..<CGImageSourceGetCount(source)
        let frames = try indices.map { try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, $0, nil)) }
        return Shown(size: CGSize(width: frames.first?.width ?? 0, height: frames.first?.height ?? 0), frames: frames,
                     delays: indices.map { gif(CGImageSourceCopyPropertiesAtIndex(source, $0, nil))[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0 },
                     loops: gif(CGImageSourceCopyProperties(source, nil))[kCGImagePropertyGIFLoopCount] as? Int)
    }

    @discardableResult
    private func encode(_ options: GIFOptions) async throws -> Shown {
        try await GIFEncoder.encode(movie: movie, to: gif, options) { _ in }
        return try read(gif)
    }

    private func tones(_ count: Int) -> [TestMedia.Tone] { (0..<count).map { [.warm, .cool, .grey][$0 % 3] } }

    // MARK: The file

    func testGIFHasTheExpectedFrameCountAndDelay() async throws {
        try await TestMedia.writeMovie(to: movie, tones: tones(20))
        let shown = try await encode(GIFOptions(fps: 10))
        XCTAssertEqual(shown.frames.count, 20)
        for delay in shown.delays { XCTAssertEqual(delay, 0.1, accuracy: 0.001) }
        XCTAssertEqual(shown.size, CGSize(width: 320, height: 180))
    }

    func testGIFLoopsForever() async throws {
        try await TestMedia.writeMovie(to: movie, tones: tones(3))
        let shown = try await encode(GIFOptions())
        XCTAssertEqual(shown.loops, 0)
    }

    /// 15 frames a second are 6.67 hundredths of a second each, and a GIF
    /// counts in whole ones.
    func testGIFIsAsLongAsTheMovie() async throws {
        try await TestMedia.writeMovie(to: movie, tones: tones(45), fps: 15)
        let shown = try await encode(GIFOptions())
        XCTAssertEqual(shown.frames.count, 45)
        XCTAssertEqual(shown.length, 3, accuracy: 0.011)
    }

    /// A recording has a picture only when the screen changed.
    func testAStillScreenKeepsItsTime() async throws {
        let writer = try MovieWriter(url: movie, size: CGSize(width: 320, height: 180), fps: 15, now: { CMTime(seconds: 12.5, preferredTimescale: 600) })
        for (seconds, tone) in [(10.0, TestMedia.Tone.warm), (10.2, .cool), (11.2, .grey)] {
            for _ in 0..<2000 where !writer.isReady { try await Task.sleep(for: .milliseconds(1)) }
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            writer.append(video: try TestMedia.frame(try TestMedia.pixelBuffer(width: 320, height: 180, tone: tone), at: time))
        }
        let length = try await writer.finish()
        XCTAssertEqual(length, 2.5, accuracy: 0.001)
        let shown = try await encode(GIFOptions())
        XCTAssertEqual(shown.frames.count, 3)
        for (delay, expected) in zip(shown.delays, [0.2, 1.0, 1.3]) { XCTAssertEqual(delay, expected, accuracy: 0.011) }
    }

    /// The colours of the screen, not lighter or darker ones.
    func testColoursAreThoseOfTheMovie() async throws {
        try await TestMedia.writeMovie(to: movie, tones: [.warm, .cool, .grey], width: 1600, height: 900)
        for quality in [0.2, 0.9] {
            let shown = try await encode(GIFOptions(fps: 10, quality: quality))
            for (frame, tone) in zip(shown.frames, [TestMedia.Tone.warm, .cool, .grey]) { try TestMedia.assertTone(frame, tone) }
            // To the very edge, also when it is made smaller.
            let corner = try XCTUnwrap(shown.frames[0].cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
            try TestMedia.assertTone(corner, .warm)
        }
    }

    func testOptimizeMergesIdenticalFrames() async throws {
        try await TestMedia.writeMovie(to: movie, tones: [TestMedia.Tone](repeating: .cool, count: 10))
        var shown = try await encode(GIFOptions(fps: 10))
        XCTAssertEqual(shown.frames.count, 1)
        XCTAssertEqual(shown.length, 1, accuracy: 0.001)
        shown = try await encode(GIFOptions(fps: 10, optimizes: false))
        XCTAssertEqual(shown.frames.count, 10)
        XCTAssertEqual(shown.length, 1, accuracy: 0.001)
    }

    // MARK: Options

    func testMaxWidthScalesKeepingAspect() async throws {
        XCTAssertEqual(GIFOptions().size(for: CGSize(width: 1600, height: 900)), CGSize(width: 800, height: 450))
        XCTAssertEqual(GIFOptions(maxWidth: 640).size(for: CGSize(width: 1234, height: 778)), CGSize(width: 640, height: 404))
        XCTAssertEqual(GIFOptions().size(for: CGSize(width: 320, height: 180)), CGSize(width: 320, height: 180), "never larger")
        XCTAssertEqual(GIFOptions(maxWidth: nil).size(for: CGSize(width: 1600, height: 900)), CGSize(width: 1600, height: 900))
        XCTAssertEqual(GIFOptions(maxWidth: 480).size(for: CGSize(width: 4000, height: 2)), CGSize(width: 480, height: 1), "never nothing")

        try await TestMedia.writeMovie(to: movie, tones: [.warm, .cool], width: 1600, height: 900)
        let shown = try await encode(GIFOptions())
        XCTAssertEqual(shown.size, CGSize(width: 800, height: 450))
    }

    func testQualityMapsToColourCount() {
        XCTAssertEqual([0, 0.5, 0.7, 1, -3, 9].map { GIFOptions(quality: $0).colors }, [64, 160, 198, 256, 64, 256])
        XCTAssertEqual([0, 0.5, 0.51, 1].map { GIFOptions(quality: $0).dithers }, [false, false, true, true])
    }

    // MARK: On the way

    func testProgressGoesUpToTheEnd() async throws {
        try await TestMedia.writeMovie(to: movie, tones: tones(20))
        let steps = OSAllocatedUnfairLock<[Double]>(initialState: [])
        try await GIFEncoder.encode(movie: movie, to: gif, GIFOptions()) { step in steps.withLock { $0.append(step) } }
        let all = steps.withLock { $0 }
        XCTAssertGreaterThan(all.count, 5); XCTAssertEqual(all, all.sorted()); XCTAssertEqual(try XCTUnwrap(all.last), 1, accuracy: 0.001)
        XCTAssertTrue(all.allSatisfy { (0...1).contains($0) })
    }

    func testCancelLeavesNoFile() async throws {
        try await TestMedia.writeMovie(to: movie, tones: tones(60))
        let running = OSAllocatedUnfairLock<Task<Void, Error>?>(initialState: nil)
        let (movie, gif) = (movie, gif)
        let task = Task {
            try await GIFEncoder.encode(movie: movie, to: gif, GIFOptions()) { step in if step > 0.2 { running.withLock { $0?.cancel() } } }
        }
        running.withLock { $0 = task }
        do {
            try await task.value
            XCTFail("it went on")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["a.mp4"])
    }

    /// A file that cannot be read or written leaves nothing half done.
    func testAFailureLeavesNoFile() async throws {
        try Data("no movie".utf8).write(to: movie)
        do {
            try await encode(GIFOptions())
            XCTFail("it is no movie")
        } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["a.mp4"])
        try await TestMedia.writeMovie(to: folder.appendingPathComponent("b.mp4"), tones: tones(3))
        do {
            try await GIFEncoder.encode(movie: folder.appendingPathComponent("b.mp4"), to: folder.appendingPathComponent("none/a.gif"), GIFOptions()) { _ in }
            XCTFail("there is no such folder")
        } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["a.mp4", "b.mp4"])
    }

    /// However long the movie is: 600 frames of 1.5 MB each.
    func testEncoderMemoryIsFlat() async throws {
        try await TestMedia.writeMovie(to: movie, tones: tones(600), width: 800, height: 500, fps: 15)
        let most = OSAllocatedUnfairLock<UInt64>(initialState: 0), before = Self.footprint
        try await GIFEncoder.encode(movie: movie, to: gif, GIFOptions()) { _ in most.withLock { $0 = max($0, Self.footprint) } }
        let growth = Int64(most.withLock { $0 }) - Int64(before)
        XCTAssertGreaterThan(most.withLock { $0 }, 0)
        XCTAssertLessThan(growth, 80_000_000)
    }

    private static var footprint: UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
