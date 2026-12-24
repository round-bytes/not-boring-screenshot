import AVFoundation
import XCTest
@testable import NotBoringScreenshot

/// A part of a movie, in a file of its own.
final class MovieExporterTests: XCTestCase {
    private typealias Tone = TestMedia.Tone
    private var folder: URL!
    private var out: URL!

    override func setUpWithError() throws {
        folder = try makeTempFolder("MovieExporter")
        out = folder.appendingPathComponent("trimmed.mp4")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Making and reading movies

    private func film(_ pictures: [(at: Double, tone: Tone)], seconds: Double, sounds: [SoundSource: [(from: Double, level: Float)]] = [:],
                      size: CGSize = CGSize(width: 320, height: 180)) async throws -> URL {
        let url = folder.appendingPathComponent("\(UUID().uuidString).mp4")
        try await TestMedia.film(to: url, pictures, seconds: seconds, sounds: sounds, size: size)
        return url
    }

    /// Ten pictures a second.
    private func steady(_ tone: (Double) -> Tone, seconds: Double) -> [(at: Double, tone: Tone)] {
        (0..<Int(seconds * 10)).map { (Double($0) / 10, tone(Double($0) / 10)) }
    }

    private func range(_ start: Double, _ end: Double) -> CMTimeRange {
        CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 60000), end: CMTime(seconds: end, preferredTimescale: 60000))
    }

    private func duration(_ url: URL) async throws -> Double { try await AVURLAsset(url: url).load(.duration).seconds }

    /// Every sample the file holds, played or not.
    private func samples(_ url: URL, _ type: AVMediaType = .video, track: Int = 0) async throws -> [Data] {
        let found = try await AVURLAsset(url: url).loadTracks(withMediaType: type)[track]
        let file = try Data(contentsOf: url)
        guard let cursor = found.makeSampleCursorAtFirstSampleInDecodeOrder() else { return [] }
        var all: [Data] = []
        repeat {
            let place = cursor.currentSampleStorageRange
            all.append(file[Int(place.offset)..<Int(place.offset + place.length)])
        } while cursor.stepInDecodeOrder(byCount: 1) == 1
        return all
    }

    /// How loud each tenth of a second is.
    private func loudness(_ url: URL, track: Int = 0) async throws -> [Float] {
        let sound = try await TestMedia.sound(of: url)[track][0]
        return stride(from: 0, to: sound.count - 4799, by: 4800).map { sound[$0..<($0 + 4800)].map(abs).max() ?? 0 }
    }

    /// The colours a movie itself has are a little off what was recorded.
    private func assertClose(_ found: Tone, _ expected: Tone, within tolerance: Int = 12, _ message: String = "", file: StaticString = #filePath,
                             line: UInt = #line) {
        let off = [(found.red, expected.red), (found.green, expected.green), (found.blue, expected.blue)].map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(off, tolerance, "\(found) is not \(expected) \(message)", file: file, line: line)
    }

    // MARK: The range

    func testExportTrimsToTheRange() async throws {
        let movie = try await film(steady({ $0 < 1 ? .warm : $0 < 2 ? .cool : .grey }, seconds: 3), seconds: 3)
        try await MovieExporter.export(movie, range: range(1, 2), muteAudio: false, to: out)
        let length = try await duration(out), frames = try await TestMedia.frames(of: out)
        XCTAssertEqual(length, 1, accuracy: 0.02)
        XCTAssertEqual(frames.count, 10)
        XCTAssertEqual(try XCTUnwrap(frames.first).time, 0, accuracy: 0.001)
        for frame in frames { assertClose(frame.tone, .cool, "at \(frame.time)") }
        XCTAssertEqual(try TestMedia.tone(of: PosterFrame.image(for: out, media: .video)).blue, 190, accuracy: 12)
    }

    /// What was cut is not in the file: it could be something not meant to be
    /// seen.
    func testNothingOfWhatWasCutIsInTheFile() async throws {
        let movie = try await film(steady({ $0 < 1 ? .warm : .cool }, seconds: 4), seconds: 4, sounds: [.computer: [(0, 0.5)]])
        for (start, end) in [(1.0, 2.0), (0, 1.5), (2, 3), (2.5, 4)] {
            try? FileManager.default.removeItem(at: out)
            try await MovieExporter.export(movie, range: range(start, end), muteAudio: false, to: out)
            let pictures = try await samples(out), sounds = try await samples(out, .audio)
            XCTAssertEqual(pictures.count, Int(((end - start) * 10).rounded()), "\(start) to \(end)")
            // A packet is 21 ms; the decoder needs a few to start with.
            XCTAssertLessThanOrEqual(Double(sounds.count) * 1024 / 48000, end - start + 0.15, "\(start) to \(end)")
        }
    }

    /// The pictures are only written anew when they must be.
    func testPicturesAreKeptAsTheyAreFromAKeyFrameOn() async throws {
        let movie = try await film(steady({ Int($0 * 10) % 2 == 0 ? .warm : .cool }, seconds: 4), seconds: 4)
        let all = try await samples(movie)
        for (start, end) in [(0.0, 1.5), (2, 3), (0, 4)] {
            try? FileManager.default.removeItem(at: out)
            try await MovieExporter.export(movie, range: range(start, end), muteAudio: false, to: out)
            let kept = try await samples(out)
            XCTAssertEqual(kept, Array(all[Int(start * 10)..<Int(end * 10)]), "\(start) to \(end)")
        }
        try? FileManager.default.removeItem(at: out)
        try await MovieExporter.export(movie, range: range(0.5, 1.5), muteAudio: false, to: out)
        let anew = try await samples(out)
        XCTAssertNotEqual(anew, Array(all[5..<15])); XCTAssertEqual(anew.count, 10)
    }

    /// A still screen has few pictures: the one that shows at the start came
    /// before it.
    func testTheMovieStartsWithThePictureThatShowsThen() async throws {
        let movie = try await film([(0, .warm), (0.5, .cool), (3, .grey)], seconds: 4)
        for start in [1.0, 0.25] {
            try? FileManager.default.removeItem(at: out)
            try await MovieExporter.export(movie, range: range(start, 3.5), muteAudio: false, to: out)
            let frames = try await TestMedia.frames(of: out), length = try await duration(out)
            let expected: [(Double, Tone)] = start == 1 ? [(0, .cool), (2, .grey)] : [(0, .warm), (0.25, .cool), (2.75, .grey)]
            XCTAssertEqual(length, 3.5 - start, accuracy: 0.02)
            XCTAssertEqual(frames.count, expected.count, "from \(start): \(frames)")
            for (frame, wanted) in zip(frames, expected) {
                XCTAssertEqual(frame.time, wanted.0, accuracy: 0.02)
                assertClose(frame.tone, wanted.1, "from \(start) at \(frame.time)")
            }
        }
    }

    func testARangePastTheEndStopsThere() async throws {
        let movie = try await film(steady({ _ in .warm }, seconds: 2), seconds: 2)
        try await MovieExporter.export(movie, range: range(1.5, 9), muteAudio: false, to: out)
        let length = try await duration(out)
        XCTAssertEqual(length, 0.5, accuracy: 0.02)
    }

    // MARK: Pictures

    func testPicturesWrittenAnewKeepTheirSizeAndColours() async throws {
        let movie = try await film(steady({ Int($0 * 10) % 2 == 0 ? .warm : .cool }, seconds: 2), seconds: 2, size: CGSize(width: 642, height: 362))
        try await MovieExporter.export(movie, range: range(0.5, 1.5), muteAudio: false, to: out)
        let before = try await TestMedia.frames(of: movie)[5..<15], after = try await TestMedia.frames(of: out)
        XCTAssertEqual(after.count, 10)
        for (was, now) in zip(before, after) { assertClose(now.tone, was.tone, within: 3, "at \(now.time)") }
        var formats: [[String]] = []
        for url in [movie, out!] {
            let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
            let format = try await XCTUnwrap(tracks.first).load(.formatDescriptions)[0]
            let size = CMVideoFormatDescriptionGetDimensions(format)
            let colours = [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionExtension_YCbCrMatrix]
            formats.append(["\(size.width) \(size.height)", "\(format.mediaSubType)"] + colours.map { "\(CMFormatDescriptionGetExtension(format, extensionKey: $0) as Any)" })
        }
        XCTAssertEqual(formats[0], formats[1])
    }

    // MARK: Sound

    func testMuteRemovesAudioTracks() async throws {
        let movie = try await film(steady({ _ in .warm }, seconds: 2), seconds: 2, sounds: [.computer: [(0, 0.5)], .microphone: [(0, 0.5)]])
        try await MovieExporter.export(movie, range: range(0, 2), muteAudio: true, to: out)
        let tracks = try await AVURLAsset(url: out).loadTracks(withMediaType: .audio), length = try await duration(out)
        XCTAssertEqual(tracks.count, 0); XCTAssertEqual(length, 2, accuracy: 0.02)
        let before = try await samples(movie), after = try await samples(out)
        XCTAssertEqual(before, after, "the pictures are the same")
    }

    func testEachSoundKeepsATrackOfItsOwn() async throws {
        let movie = try await film(steady({ _ in .warm }, seconds: 3), seconds: 3, sounds: [.computer: [(0, 0.2)], .microphone: [(0, 0.8)]])
        for start in [0.0, 1.0] {
            try? FileManager.default.removeItem(at: out)
            try await MovieExporter.export(movie, range: range(start, 2.5), muteAudio: false, to: out)
            let tracks = try await TestMedia.sound(of: out)
            XCTAssertEqual(tracks.count, 2)
            var levels: [Float] = []
            for index in tracks.indices {
                XCTAssertEqual(Double(tracks[index][0].count) / 48000, 2.5 - start, accuracy: 0.05)
                levels.append(try await loudness(out, track: index)[5])
            }
            XCTAssertEqual(try XCTUnwrap(levels.min()), 0.2, accuracy: 0.05); XCTAssertEqual(try XCTUnwrap(levels.max()), 0.8, accuracy: 0.05)
        }
    }

    func testSoundStaysWithThePicture() async throws {
        let movie = try await film(steady({ $0 < 2 ? .warm : .cool }, seconds: 4), seconds: 4, sounds: [.computer: [(0, 0), (2, 0.6)]])
        for start in [1.25, 0] {
            try? FileManager.default.removeItem(at: out)
            try await MovieExporter.export(movie, range: range(start, 3.5), muteAudio: false, to: out)
            let turned = try await TestMedia.frames(of: out).first { $0.tone.blue > 150 }?.time
            let sound = try await TestMedia.sound(of: out)[0][0]
            let heard = sound.firstIndex { abs($0) > 0.1 }.map { Double($0) / 48000 }
            XCTAssertEqual(try XCTUnwrap(turned), 2 - start, accuracy: 0.02, "from \(start)")
            XCTAssertEqual(try XCTUnwrap(heard), 2 - start, accuracy: 0.03, "from \(start)")
        }
    }

    // MARK: How it goes

    func testProgressGoesUpToTheEnd() async throws {
        let movie = try await film(steady({ _ in .warm }, seconds: 3), seconds: 3)
        let seen = Seen()
        try await MovieExporter.export(movie, range: range(0.5, 3), muteAudio: false, to: out) { seen.add($0) }
        XCTAssertEqual(seen.all, seen.all.sorted()); XCTAssertGreaterThan(seen.all.count, 3)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(seen.all.first), 0); XCTAssertEqual(try XCTUnwrap(seen.all.last), 1, accuracy: 0.05)
    }

    func testCancellingLeavesNoFile() async throws {
        let movie = try await film(steady({ _ in .warm }, seconds: 4), seconds: 4), out = out!, range = range(0.5, 4)
        let started = expectation(description: "started")
        started.assertForOverFulfill = false
        let work = Task {
            try await MovieExporter.export(movie, range: range, muteAudio: false, to: out) { _ in
                started.fulfill()
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        await fulfillment(of: [started], timeout: 5)
        work.cancel()
        do { try await work.value; XCTFail("it was cancelled") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
    }

    func testWhatIsNotAMovieIsAnError() async throws {
        let text = folder.appendingPathComponent("text.mp4")
        try Data("not a movie".utf8).write(to: text)
        do { try await MovieExporter.export(text, range: range(0, 1), muteAudio: false, to: out); XCTFail("no error") } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: text.path))
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var found: [Double] = []
        func add(_ value: Double) { lock.withLock { found.append(value) } }
        var all: [Double] { lock.withLock { found } }
    }
}
