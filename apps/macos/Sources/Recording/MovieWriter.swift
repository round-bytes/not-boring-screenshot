import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Writes a recording's pictures and sound to an MP4 file as they arrive.
///
/// Nothing is kept: a picture that comes while the encoder is busy is left
/// out for the next one, so memory does not grow with the length or the size
/// of a recording. Two are held at most: the newest, for a screen that does
/// not change, and the last one left out, which is written after all when no
/// other comes.
final class MovieWriter: @unchecked Sendable {
    enum Failure: LocalizedError {
        case nothingRecorded, unsupported

        var errorDescription: String? {
            switch self {
            case .nothingRecorded: return "No picture was recorded."
            case .unsupported: return "This Mac cannot write a movie of this size."
            }
        }
    }

    /// Called once, on any thread, when nothing more can be written.
    var onFailure: ((Error) -> Void)?

    private let queue = DispatchQueue(label: "com.roundbytes.notboringscreenshot.movie", qos: .userInitiated)
    private let url: URL
    private let writer: AVAssetWriter
    private let pictures: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let frame: CMTime
    /// The clock the samples' times are from.
    private let now: () -> CMTime
    // Only on `queue`.
    /// The sounds that still come.
    private var sounds: [SoundSource: SoundTrack] = [:]
    private var timeline = RecordingTimeline()
    private var newest: CVPixelBuffer?
    /// The last picture the encoder had no time for, and when it is shown.
    private var missed: (picture: CVPixelBuffer, time: CMTime)?
    private var lastTime: CMTime?
    private var failure: Error?
    private var isClosed = false

    /// Bits for each pixel of each frame: 5 Mbit/s for 1080p at 30 frames a
    /// second, 45 for the largest picture at 60. Sharp for text that scrolls;
    /// a still screen takes far less.
    private static let bitsPerPixel = 0.08
    /// How often the last picture is tried at the end: for a second.
    private static let lastChances = 200
    /// Small areas still need to look like the screen.
    private static let lowestRate = 1_000_000.0
    static let timescale: CMTimeScale = 60000

    /// How pictures are encoded, here and when a recording is cut.
    static func pictureSettings(size: CGSize, fps: Int) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(Double(size.width * size.height) * Double(fps) * bitsPerPixel, lowestRate),
                AVVideoMaxKeyFrameIntervalDurationKey: 2, AVVideoAllowFrameReorderingKey: false, AVVideoExpectedSourceFrameRateKey: fps,
            ] as [String: Any],
        ]
    }

    /// `sounds` are the sources there will be sound from; each has a track of
    /// its own.
    init(url: URL, size: CGSize, fps: Int, sounds: [SoundSource] = [], isMono: Bool = false,
         now: @escaping () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) }) throws {
        self.url = url
        self.now = now
        frame = CMTime(value: 1, timescale: CMTimeScale(max(fps, 1)))
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieTimeScale = Self.timescale
        let settings = Self.pictureSettings(size: size, fps: fps)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw Failure.unsupported }
        pictures = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        pictures.expectsMediaDataInRealTime = true
        pictures.mediaTimeScale = Self.timescale
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: pictures, sourcePixelBufferAttributes: nil)
        writer.add(pictures)
        for source in SoundSource.allCases where sounds.contains(source) {
            let track = try SoundTrack(channels: isMono ? 1 : 2)
            writer.add(track.input)
            self.sounds[source] = track
        }
        guard writer.startWriting() else {
            try? FileManager.default.removeItem(at: url)
            throw writer.error ?? Failure.unsupported
        }
        writer.startSession(atSourceTime: .zero)
    }

    /// Whether the encoder would take a picture and sound now.
    var isReady: Bool {
        queue.sync { pictures.isReadyForMoreMediaData && sounds.values.allSatisfy(\.input.isReadyForMoreMediaData) }
    }

    /// Recorded time so far, without the pauses.
    var recordedTime: TimeInterval { queue.sync { timeline.recorded(at: now()).seconds } }

    // MARK: Samples, on the source's thread

    /// The caller waits for the encoder to take the picture, not for it to
    /// be encoded: a queue here could grow without end.
    func append(video sample: CMSampleBuffer) {
        guard Self.isWhole(sample), let picture = CMSampleBufferGetImageBuffer(sample) else { return }
        let moment = CMSampleBufferGetPresentationTimeStamp(sample)
        queue.sync {
            guard canWrite else { return }
            newest = picture
            guard !timeline.isPaused || timeline.start != nil else { return }
            timeline.begin(at: moment)
            // Taken in a pause that is over by now: it is what the screen shows.
            guard let time = timeline.time(of: moment) ?? timeline.time(of: now()) else { return }
            write(picture, at: time)
        }
    }

    func append(audio sample: CMSampleBuffer, from source: SoundSource) {
        queue.sync {
            guard canWrite, let sound = sounds[source] else { return }
            if !sound.write(sample, on: timeline) { gaveUp() }
        }
    }

    /// Nothing more comes from `source`: its track ends here, and the rest
    /// of the movie goes on.
    func endSound(from source: SoundSource) {
        queue.sync {
            guard canWrite, let sound = sounds.removeValue(forKey: source) else { return }
            sound.input.markAsFinished()
        }
    }

    /// Writes a picture that was left out, and keeps the sound as long as the
    /// movie while nothing is heard. Called now and then.
    func keepUp() {
        queue.sync {
            guard canWrite else { return }
            catchUp()
            let time = timeline.recorded(at: now())
            if !sounds.values.allSatisfy({ $0.keepUp(with: time) }) { gaveUp() }
        }
    }

    // MARK: Pausing

    func pause() {
        queue.sync { timeline.pause(at: now()) }
    }

    func resume() {
        queue.sync {
            guard canWrite, timeline.isPaused else { return }
            let moment = now()
            timeline.resume(at: moment)
            // The screen may have changed meanwhile and not change again.
            guard let newest else { return }
            timeline.begin(at: moment)
            if let time = timeline.time(of: moment) { write(newest, at: time) }
        }
    }

    // MARK: Ending

    /// Completes the file and returns the movie's length. When there is no
    /// movie it throws, and leaves no file.
    func finish() async throws -> TimeInterval {
        for _ in 0..<Self.lastChances where !hasCaughtUp() { try? await Task.sleep(for: .milliseconds(5)) }
        do {
            let end: CMTime = try queue.sync {
                defer { close() }
                if let failure { throw failure }
                guard !isClosed, lastTime != nil else { throw Failure.nothingRecorded }
                guard writer.status == .writing else { throw writer.error ?? Failure.unsupported }
                // The last picture stays until the end, for a frame at least.
                let end = CMTimeMaximum(timeline.recorded(at: now()), frame)
                writer.endSession(atSourceTime: end)
                pictures.markAsFinished()
                sounds.values.forEach { $0.input.markAsFinished() }
                return end
            }
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? Failure.unsupported }
            return end.seconds
        } catch {
            await remove()
            throw error
        }
    }

    /// Gives the recording up and removes its file.
    func cancel() async {
        await remove()
    }

    private func remove() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                close()
                if writer.status == .writing { writer.cancelWriting() }
                try? FileManager.default.removeItem(at: url)
                done.resume()
            }
        }
    }

    /// Ends the recording because of `error`.
    func fail(_ error: Error) {
        queue.sync { report(error) }
    }

    // MARK: On the queue

    private var canWrite: Bool { !isClosed && failure == nil }

    private func close() {
        isClosed = true
        newest = nil
        missed = nil
    }

    private func gaveUp() { report(writer.error ?? Failure.unsupported) }

    private func report(_ error: Error) {
        guard canWrite else { return }
        failure = error
        onFailure?(error)
    }

    private func hasCaughtUp() -> Bool {
        queue.sync {
            if canWrite { catchUp() }
            return missed == nil || !canWrite
        }
    }

    private func catchUp() {
        if let missed { write(missed.picture, at: missed.time) }
    }

    private func write(_ picture: CVPixelBuffer, at time: CMTime) {
        guard lastTime.map({ time > $0 }) ?? true else { return }
        guard pictures.isReadyForMoreMediaData else {
            missed = (picture, time)
            return
        }
        missed = nil
        if CVBufferCopyAttachment(picture, kCVImageBufferCGColorSpaceKey, nil) == nil,
           CVBufferCopyAttachment(picture, kCVImageBufferColorPrimariesKey, nil) == nil {
            // Without one the encoder takes the values for something else and
            // the movie comes out lighter than the screen.
            CVBufferSetAttachment(picture, kCVImageBufferCGColorSpaceKey, CGColorSpace(name: CGColorSpace.sRGB)!, .shouldPropagate)
        }
        guard adaptor.append(picture, withPresentationTime: time) else { return gaveUp() }
        lastTime = time
    }

    /// Whether the sample carries a picture: the stream also sends samples
    /// that only say that nothing changed.
    private static func isWhole(_ sample: CMSampleBuffer) -> Bool {
        guard CMSampleBufferIsValid(sample) else { return false }
        let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first
        guard let status = info?[.status] as? Int else { return true }
        return status == SCFrameStatus.complete.rawValue
    }
}
