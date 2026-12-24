import AVFoundation
import CoreMedia
import ScreenCaptureKit
import XCTest
@testable import NotBoringScreenshot

/// The movie file, from made-up pictures and sound.
final class MovieWriterTests: XCTestCase {
    private var tmp: URL!
    private var url: URL!
    private var clock: TestClock!
    private let size = CGSize(width: 640, height: 360)
    private var warm: CVPixelBuffer!, cool: CVPixelBuffer!

    override func setUpWithError() throws {
        tmp = try makeTempFolder("MovieWriterTests")
        url = tmp.appendingPathComponent("a.mp4")
        clock = TestClock()
        warm = try TestMedia.pixelBuffer(width: 640, height: 360, tone: .warm)
        cool = try TestMedia.pixelBuffer(width: 640, height: 360, tone: .cool)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tmp)
    }

    private func makeWriter(sounds: [SoundSource] = [], isMono: Bool = false) throws -> MovieWriter {
        try MovieWriter(url: url, size: size, fps: 30, sounds: sounds, isMono: isMono, now: { [clock] in clock!.now })
    }

    /// The encoder drops what comes faster than it can take; a test hands it
    /// minutes in seconds, so it waits, and not for ever.
    private func untilReady(_ writer: MovieWriter) async throws {
        for _ in 0..<2000 where !writer.isReady { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertTrue(writer.isReady, "the encoder is stuck")
    }

    /// `seconds` of frames of one tone, as the clock goes.
    private func film(_ writer: MovieWriter, _ picture: CVPixelBuffer, seconds: Double, fps: Double = 30) async throws {
        for _ in 0..<Int((seconds * fps).rounded()) {
            try await untilReady(writer)
            writer.append(video: try TestMedia.frame(picture, at: clock.now))
            clock.advance(1 / fps)
        }
    }

    private func tracks(_ type: AVMediaType) async throws -> [AVAssetTrack] {
        try await AVURLAsset(url: url).loadTracks(withMediaType: type)
    }

    private func assertInOrder(_ times: [TimeInterval], file: StaticString = #filePath, line: UInt = #line) {
        for (a, b) in zip(times, times.dropFirst()) { XCTAssertGreaterThan(b, a, file: file, line: line) }
    }

    // MARK: Pictures

    func testWriterProducesAMovieOfTheRightSizeAndDuration() async throws {
        let writer = try makeWriter()
        try await film(writer, warm, seconds: 1)
        XCTAssertEqual(writer.recordedTime, 1, accuracy: 0.001)
        let length = try await writer.finish()
        XCTAssertEqual(length, 1, accuracy: 0.001)
        let video = try await tracks(.video), sound = try await tracks(.audio)
        XCTAssertEqual(video.count, 1); XCTAssertEqual(sound.count, 0)
        let found = try await video[0].load(.naturalSize), duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(found, size)
        XCTAssertEqual(duration, 1, accuracy: 0.05)
        let frames = try await TestMedia.frames(of: url)
        XCTAssertEqual(frames.count, 30)
        XCTAssertEqual(try XCTUnwrap(frames.first).time, 0, accuracy: 0.001, "the first picture is the start")
    }

    func testPicturesKeepTheirColours() async throws {
        // One buffer says it is sRGB, as the screen's do; the other says nothing.
        let plain = try TestMedia.pixelBuffer(width: 640, height: 360, tone: .warm)
        CVBufferRemoveAllAttachments(plain)
        for (name, buffer) in [("sRGB", try XCTUnwrap(warm)), ("unmarked", plain)] {
            url = tmp.appendingPathComponent("\(name).mp4")
            let writer = try makeWriter()
            try await film(writer, buffer, seconds: 0.2)
            _ = try await writer.finish()
            try TestMedia.assertTone(try PosterFrame.image(for: url, media: .video), .warm)
        }
    }

    func testIncompleteFramesAreSkipped() async throws {
        let writer = try makeWriter()
        for status in [SCFrameStatus.blank, .idle, .started, .suspended] {
            writer.append(video: try TestMedia.frame(cool, at: clock.now, status: status))
            clock.advance(0.1)
        }
        try await film(writer, warm, seconds: 0.5)
        writer.append(video: try TestMedia.frame(cool, at: clock.now, status: .idle))
        let length = try await writer.finish()
        XCTAssertEqual(length, 0.5, accuracy: 0.001, "the movie starts at the first whole picture")
        let frames = try await TestMedia.frames(of: url)
        XCTAssertEqual(frames.count, 15)
    }

    func testAStillScreenLastsAsLongAsItWasRecorded() async throws {
        let writer = try makeWriter()
        try await film(writer, warm, seconds: 0.1)
        clock.advance(4.9)                                       // nothing on the screen changes
        let length = try await writer.finish()
        XCTAssertEqual(length, 5, accuracy: 0.001)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(duration, 5, accuracy: 0.05)
    }

    /// The screen changes while the encoder is busy, and then not again: that
    /// one picture is all there is of the rest of the recording.
    func testAPictureTheEncoderHadNoTimeForIsNotLost() async throws {
        for (name, keepsUp) in [("while it goes on", true), ("at the end", false)] {
            url = tmp.appendingPathComponent("\(keepsUp).mp4")
            let writer = try makeWriter()
            for _ in 0..<500 {
                writer.append(video: try TestMedia.frame(warm, at: clock.now))
                clock.advance(1 / 30)
                if !writer.isReady { break }
            }
            let change = writer.recordedTime
            writer.append(video: try TestMedia.frame(cool, at: clock.now))
            clock.advance(3)
            if keepsUp {
                try await untilReady(writer)
                writer.keepUp()
            }
            let length = try await writer.finish()
            XCTAssertEqual(length, change + 3, accuracy: 0.001)
            let last = try await TestMedia.frames(of: url).last
            XCTAssertEqual(try XCTUnwrap(last).time, change, accuracy: 0.001, "\(name): shown from when it was taken")
            XCTAssertGreaterThan(try XCTUnwrap(last).tone.blue, 150, name)
        }
    }

    func testNothingRecordedLeavesNoFile() async throws {
        let writer = try makeWriter()
        do {
            _ = try await writer.finish()
            XCTFail("there is no movie")
        } catch {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAFolderThatCannotBeWrittenIsAnError() {
        url = URL(fileURLWithPath: "/nonexistent/nbs/a.mp4")
        XCTAssertThrowsError(try makeWriter())
    }

    // MARK: Pauses

    func testPauseGapIsRemoved() async throws {
        let writer = try makeWriter()
        try await film(writer, warm, seconds: 1)
        writer.pause()
        try await film(writer, warm, seconds: 5)
        XCTAssertEqual(writer.recordedTime, 1, accuracy: 0.001, "the time stands still")
        writer.resume()
        try await film(writer, warm, seconds: 1)
        let length = try await writer.finish()
        XCTAssertEqual(length, 2, accuracy: 0.001)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(duration, 2, accuracy: 0.05)
        let times = try await TestMedia.frames(of: url).map(\.time)
        assertInOrder(times)
        XCTAssertLessThan(zip(times, times.dropFirst()).map { $1 - $0 }.max() ?? 1, 0.07, "no hole where the pause was")
    }

    func testTimestampsNeverGoBackwardsAfterSeveralPauses() async throws {
        let writer = try makeWriter()
        for pause in [0.013, 3, 0.4, 0.001] {
            try await film(writer, warm, seconds: 0.5)
            let late = try TestMedia.frame(warm, at: clock.now)
            clock.advance(0.01)
            writer.pause()
            writer.pause()                                       // twice is once
            clock.advance(pause)
            writer.resume()
            writer.resume()
            writer.append(video: late)                           // taken before the pause, delivered after it
        }
        writer.pause()
        clock.advance(2)
        let length = try await writer.finish()                   // stopped while paused
        XCTAssertEqual(length, 4 * 0.51, accuracy: 0.001)
        assertInOrder(try await TestMedia.frames(of: url).map(\.time))
    }

    func testAPictureThatChangedDuringThePauseIsShownAfterIt() async throws {
        let writer = try makeWriter()
        try await film(writer, warm, seconds: 0.5)
        writer.pause()
        writer.append(video: try TestMedia.frame(cool, at: clock.now))
        clock.advance(3)
        writer.resume()
        clock.advance(1)                                         // and then nothing moves any more
        let length = try await writer.finish()
        XCTAssertEqual(length, 1.5, accuracy: 0.001)
        let last = try await TestMedia.frames(of: url).last
        XCTAssertEqual(try XCTUnwrap(last).time, 0.5, accuracy: 0.04)
        XCTAssertGreaterThan(try XCTUnwrap(last).tone.blue, 150, "the new picture")
    }

    func testAMovieCanStartPaused() async throws {
        let writer = try makeWriter()
        writer.pause()
        writer.append(video: try TestMedia.frame(warm, at: clock.now))
        clock.advance(2)
        writer.resume()
        clock.advance(1)
        let length = try await writer.finish()
        XCTAssertEqual(length, 1, accuracy: 0.001)
    }

    // MARK: Sound

    /// A 440 Hz tone or silence, in buffers that do not line up with the
    /// frames or the pauses.
    private func buffer(at time: CMTime, loud: Bool) throws -> CMSampleBuffer {
        let wave = (0..<960).map { loud ? 0.5 * sinf(Float($0) * 2 * .pi * 440 / 48000) : 0 }
        return try TestMedia.sound(at: time, channels: [wave, wave])
    }

    private func onset(of channel: [Float]) -> TimeInterval? {
        channel.firstIndex { abs($0) > 0.2 }.map { Double($0) / 48000 }
    }

    /// Pictures and sound of the same moments. `loud` turns the tone and the
    /// cool picture on together.
    private func film(_ writer: MovieWriter, seconds: Double, loud: Bool) async throws {
        let end = clock.now.seconds + seconds
        var picture = clock.now.seconds
        while clock.now.seconds < end - 0.0001 {
            try await untilReady(writer)
            if clock.now.seconds >= picture {
                writer.append(video: try TestMedia.frame(loud ? cool : warm, at: clock.now))
                picture += 1.0 / 30
            }
            writer.append(audio: try buffer(at: clock.now, loud: loud), from: .computer)
            clock.advance(960.0 / 48000)
        }
    }

    func testAudioIsShiftedWithVideoAcrossAPause() async throws {
        let writer = try makeWriter(sounds: [.computer])
        for _ in 0..<12 {
            try await film(writer, seconds: 0.2, loud: false)
            clock.advance(0.011)
            writer.pause()
            try await film(writer, seconds: 0.3, loud: true)     // must not be heard
            clock.advance(0.009)
            writer.resume()
            clock.advance(0.004)
        }
        let recorded = writer.recordedTime
        try await film(writer, seconds: 0.5, loud: true)
        _ = try await writer.finish()

        let sound = try await TestMedia.sound(of: url)
        XCTAssertEqual(sound.count, 1)
        let heard = try XCTUnwrap(onset(of: sound[0][0]))
        let frames = try await TestMedia.frames(of: url)
        // The pauses' own pictures are cool too, for a moment at each resume,
        // so what counts is the last change.
        let lastWarm = try XCTUnwrap(frames.last { $0.tone.red > 150 }), seen = try XCTUnwrap(frames.first { $0.time > lastWarm.time })
        XCTAssertEqual(heard, recorded, accuracy: 1.0 / 30, "the sound is where it was recorded")
        XCTAssertEqual(heard, seen.time, accuracy: 0.05, "and with its picture")
    }

    func testMissingSoundIsSilenceNotAShift() async throws {
        let writer = try makeWriter(sounds: [.computer])
        try await film(writer, warm, seconds: 3)                 // pictures alone
        XCTAssertEqual(writer.recordedTime, 3, accuracy: 0.001)
        try await film(writer, seconds: 0.5, loud: true)
        clock.advance(0.2)                                       // a hole
        try await film(writer, seconds: 0.5, loud: true)
        _ = try await writer.finish()
        let channel = try await TestMedia.sound(of: url)[0][0]
        XCTAssertEqual(try XCTUnwrap(onset(of: channel)), 3, accuracy: 1.0 / 30)
        XCTAssertEqual(Double(channel.count) / 48000, 4.2, accuracy: 0.05)
        let inHole = channel[Int(3.58 * 48000)..<Int(3.64 * 48000)].map(abs).max() ?? 1
        XCTAssertLessThan(inHole, 0.05)
    }

    func testSoundGoesOnOverAStillScreen() async throws {
        let writer = try makeWriter(sounds: [.computer])
        writer.append(video: try TestMedia.frame(warm, at: clock.now))
        for index in 0..<1500 {                                  // half a minute
            try await untilReady(writer)
            writer.append(audio: try buffer(at: clock.now, loud: index >= 1450), from: .computer)
            clock.advance(960.0 / 48000)
        }
        let length = try await writer.finish()
        XCTAssertEqual(length, 30, accuracy: 0.001)
        let sound = try await TestMedia.sound(of: url)
        XCTAssertEqual(try XCTUnwrap(onset(of: sound[0][0])), 29, accuracy: 1.0 / 30)
    }

    func testAQuietSourceKeepsItsPlace() async throws {
        let writer = try makeWriter(sounds: [.computer])
        writer.append(video: try TestMedia.frame(warm, at: clock.now))
        for _ in 0..<40 {                                        // ten seconds, nothing heard, nothing moving
            clock.advance(0.25)
            writer.keepUp()
        }
        for _ in 0..<50 {
            try await untilReady(writer)
            writer.append(audio: try buffer(at: clock.now, loud: true), from: .computer)
            clock.advance(960.0 / 48000)
        }
        _ = try await writer.finish()
        let sound = try await TestMedia.sound(of: url)
        XCTAssertEqual(try XCTUnwrap(onset(of: sound[0][0])), 10, accuracy: 1.0 / 30)
    }

    // MARK: More than one source

    /// A tone as loud as `level`; a buffer is a whole number of its waves.
    private func tone(_ level: Float) -> [Float] { (0..<960).map { level * sinf(Float($0) * 2 * .pi * 500 / 48000) } }

    /// Pictures, and from each source a tone of the given loudness on each
    /// of its channels.
    private func film(_ writer: MovieWriter, seconds: Double, _ levels: [SoundSource: [Float]]) async throws {
        for _ in 0..<Int((seconds * 50).rounded()) {
            try await untilReady(writer)
            writer.append(video: try TestMedia.frame(warm, at: clock.now))
            for (source, channels) in levels { writer.append(audio: try TestMedia.sound(at: clock.now, channels: channels.map(tone)), from: source) }
            clock.advance(0.02)
        }
    }

    /// How loud each channel of a track is in the middle of its first second.
    private func levels(_ track: [[Float]]) -> [Float] {
        track.map { $0.count > 36000 ? $0[12000..<36000].map(abs).max() ?? 0 : 0 }
    }

    private func assertLevels(_ track: [[Float]], _ expected: [Float], _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = levels(track)
        XCTAssertEqual(found.count, expected.count, message, file: file, line: line)
        for (a, b) in zip(found, expected) { XCTAssertEqual(a, b, accuracy: 0.04, message, file: file, line: line) }
    }

    func testMovieHasOneAudioTrackPerSource() async throws {
        let writer = try makeWriter(sounds: [.microphone, .computer])
        try await film(writer, seconds: 1, [.computer: [0.4, 0.1], .microphone: [0.7]])
        _ = try await writer.finish()
        let sound = try await TestMedia.sound(of: url)
        XCTAssertEqual(sound.count, 2)
        guard sound.count == 2 else { return }
        assertLevels(sound[0], [0.7, 0.7], "the microphone first: some players play one track only")
        assertLevels(sound[1], [0.4, 0.1], "the computer's sides stay apart")
        for track in sound { XCTAssertEqual(Double(track[0].count) / 48000, 1, accuracy: 0.05) }
    }

    func testOnlyWhatIsRecordedHasATrack() async throws {
        for (sounds, count) in [([], 0), ([.microphone], 1), ([.computer], 1)] as [([SoundSource], Int)] {
            let writer = try makeWriter(sounds: sounds)
            try await film(writer, seconds: 0.5, [.computer: [0.4, 0.4], .microphone: [0.4]])
            _ = try await writer.finish()
            let found = try await tracks(.audio).count
            XCTAssertEqual(found, count, "\(sounds)")
            try FileManager.default.removeItem(at: url)
        }
    }

    func testMonoWritesOneChannel() async throws {
        let writer = try makeWriter(sounds: [.microphone, .computer], isMono: true)
        try await film(writer, seconds: 1, [.computer: [0.6, 0], .microphone: [0.7]])
        _ = try await writer.finish()
        let sound = try await TestMedia.sound(of: url)
        XCTAssertEqual(sound.map(\.count), [1, 1])
        guard sound.count == 2 else { return }
        assertLevels(sound[0], [0.7], "one channel is as loud as it was")
        assertLevels(sound[1], [0.3], "both sides are mixed")
    }

    func testASourceThatEndsLeavesTheRest() async throws {
        let writer = try makeWriter(sounds: [.microphone, .computer])
        try await film(writer, seconds: 1, [.computer: [0.4, 0.4], .microphone: [0.7]])
        writer.endSound(from: .microphone)
        // What still comes from it is not written, and the encoder does not
        // wait for more.
        try await film(writer, seconds: 9, [.computer: [0.4, 0.4], .microphone: [0.7]])
        writer.keepUp()
        let length = try await writer.finish()
        XCTAssertEqual(length, 10, accuracy: 0.001)
        let sound = try await TestMedia.sound(of: url)
        XCTAssertEqual(sound.count, 2)
        guard sound.count == 2 else { return }
        XCTAssertEqual(Double(sound[0][0].count) / 48000, 1, accuracy: 0.05)
        XCTAssertEqual(Double(sound[1][0].count) / 48000, 10, accuracy: 0.05)
    }

    // MARK: Length

    func testWriterMemoryIsFlat() async throws {
        let writer = try makeWriter(sounds: [.computer])
        try await film(writer, seconds: 5, loud: true)
        let before = Self.footprint()
        for index in 0..<3000 {
            try await untilReady(writer)
            try autoreleasepool {
                writer.append(video: try TestMedia.frame(index % 2 == 0 ? warm : cool, at: clock.now))
                writer.append(audio: try TestMedia.sound(at: clock.now, frames: 1600, level: 0.1), from: .computer)
            }
            clock.advance(1.0 / 30)
        }
        XCTAssertLessThan(Self.footprint() - before, 50, "megabytes grown over 3,000 frames")
        let length = try await writer.finish()
        XCTAssertEqual(length, 105, accuracy: 0.1)
    }

    /// Memory of this process, in megabytes.
    private static func footprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Double(info.phys_footprint) / 1_048_576
    }

    // MARK: The clock

    func testTimelineLeavesOutThePauses() {
        let at = { CMTime(seconds: $0, preferredTimescale: 1000) }
        var line = RecordingTimeline()
        XCTAssertNil(line.time(of: at(5)), "not started")
        line.begin(at: at(10))
        line.pause(at: at(12)); line.resume(at: at(20))
        line.pause(at: at(21))
        XCTAssertTrue(line.isPaused)
        XCTAssertEqual(line.time(of: at(11)), at(1))
        XCTAssertEqual(line.time(of: at(20.5)), at(2.5))
        for moment in [9, 15, 22.0] { XCTAssertNil(line.time(of: at(moment)), "\(moment)") }
        XCTAssertEqual(line.recorded(at: at(100)), at(3))
        line.resume(at: at(30))
        XCTAssertEqual(line.time(of: at(31)), at(4))
        XCTAssertEqual(line.recorded(at: at(31)), at(4))
        // What was recorded of a stretch of sound across all of it.
        let pieces = line.pieces(from: at(9), to: at(31))
        XCTAssertEqual(pieces.map(\.from), [at(10), at(20), at(30)])
        XCTAssertEqual(pieces.map(\.to), [at(12), at(21), at(31)])
    }
}
