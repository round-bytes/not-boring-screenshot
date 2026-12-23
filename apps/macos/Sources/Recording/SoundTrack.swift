import AVFoundation
import CoreMedia

/// One track of a movie's sound.
///
/// The encoder joins the buffers it is given end to end, whatever times they
/// carry, so a hole would move everything after it forward. The track
/// therefore counts what it has written: what is missing is filled with
/// silence, and what is there twice is left out.
final class SoundTrack {
    static let rate = 48000
    /// How far sound may be from its place before it is moved: well under a
    /// frame, and more than the jitter of a device's clock.
    private static let tolerance = Int64(rate / 100)
    /// The most silence written at once.
    private static let longestSilence = Int64(rate)

    let input: AVAssetWriterInput
    /// One or two.
    private let channels: Int
    private let format: CMAudioFormatDescription
    /// Frames of sound in the track.
    private(set) var written: Int64 = 0

    init(channels: Int) throws {
        self.channels = channels
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate, AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: 80_000 * channels,
        ])
        input.expectsMediaDataInRealTime = true
        let bytes = UInt32(4 * channels)
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(Self.rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytes, mFramesPerPacket: 1, mBytesPerFrame: bytes, mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
        var made: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &made)
        guard let made else { throw MovieWriter.Failure.unsupported }
        format = made
    }

    /// Writes the part of `sample` that is in the movie. False when the
    /// encoder has given up.
    func write(_ sample: CMSampleBuffer, on timeline: RecordingTimeline) -> Bool {
        guard let sound = frames(of: sample) else { return true }
        let rate = Double(Self.rate), count = sound.count / channels
        let from = CMSampleBufferGetPresentationTimeStamp(sample)
        for piece in timeline.pieces(from: from, to: from + CMTime(value: Int64(count), timescale: Int32(Self.rate))) {
            guard let time = timeline.time(of: piece.from) else { continue }
            let first = max(0, Int(((piece.from - from).seconds * rate).rounded())), last = min(count, Int(((piece.to - from).seconds * rate).rounded()))
            guard first < last else { continue }
            guard put(sound[(first * channels)..<(last * channels)], at: Int64((time.seconds * rate).rounded())) else { return false }
        }
        return true
    }

    /// Writes silence up to `time` when nothing has come for a while, so that
    /// the sound that does come finds its place at once. False when the
    /// encoder has given up.
    func keepUp(with time: CMTime) -> Bool {
        let place = Int64(time.seconds * Double(Self.rate))
        guard place - written > Int64(Self.rate) else { return true }
        return fill(to: place - Int64(Self.rate / 2)) != .failed
    }

    private enum Filled { case done, notYet, failed }

    private func put(_ sound: ArraySlice<Float>, at place: Int64) -> Bool {
        var sound = sound
        if place - written > Self.tolerance {
            switch fill(to: place) {
            case .done: break
            // The encoder is busy: this piece is lost, and silence takes its
            // place when the next one comes.
            case .notYet: return true
            case .failed: return false
            }
        } else if written - place > Self.tolerance {
            sound = sound.dropFirst(Int(written - place) * channels)
        }
        guard !sound.isEmpty, input.isReadyForMoreMediaData else { return true }
        return append(sound)
    }

    private func fill(to place: Int64) -> Filled {
        while written < place {
            guard input.isReadyForMoreMediaData else { return .notYet }
            let count = Int(min(place - written, Self.longestSilence))
            guard append([Float](repeating: 0, count: count * channels)[...]) else { return .failed }
        }
        return .done
    }

    private func append(_ sound: ArraySlice<Float>) -> Bool {
        let count = sound.count / channels, bytes = sound.count * MemoryLayout<Float>.size
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: bytes, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: bytes, flags: 0, blockBufferOut: &block)
        guard let block else { return true }
        let copied = sound.withUnsafeBytes {
            CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes)
        }
        var sample: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMTime(value: written, timescale: Int32(Self.rate)), packetDescriptions: nil, sampleBufferOut: &sample)
        guard copied == noErr, let sample else { return true }
        guard input.append(sample) else { return false }
        written += Int64(count)
        return true
    }

    /// The sound as this track's channels, interleaved; nil for a kind it
    /// does not take. Of a source with more than two channels the first two
    /// are heard. A single one goes to both sides, and two are mixed for a
    /// track with one.
    private func frames(of sample: CMSampleBuffer) -> [Float]? {
        guard let kind = CMSampleBufferGetFormatDescription(sample)?.audioStreamBasicDescription, kind.mFormatID == kAudioFormatLinearPCM,
              kind.mFormatFlags & kAudioFormatFlagIsFloat != 0, kind.mBitsPerChannel == 32, kind.mSampleRate == Double(Self.rate) else { return nil }
        let count = CMSampleBufferGetNumSamples(sample), sources = Int(kind.mChannelsPerFrame)
        let isInterleaved = kind.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        guard count > 0, sources > 0 else { return nil }
        return try? sample.withAudioBufferList { list, _ -> [Float]? in
            // Where each side's values are, and how far apart.
            let sides: [(UnsafePointer<Float>, Int)] = (0..<2).compactMap { side in
                let source = min(side, sources - 1), buffer = isInterleaved ? 0 : source
                guard buffer < list.count, let data = list[buffer].mData else { return nil }
                let step = isInterleaved ? sources : 1
                guard Int(list[buffer].mDataByteSize) >= count * step * 4 else { return nil }
                return (UnsafePointer(data.assumingMemoryBound(to: Float.self)) + (isInterleaved ? source : 0), step)
            }
            guard sides.count == 2 else { return nil }
            let (left, step) = sides[0], (right, _) = sides[1]
            return [Float](unsafeUninitializedCapacity: count * channels) { out, size in
                for frame in 0..<count {
                    let (one, other) = (left[frame * step], right[frame * step])
                    if channels == 1 {
                        out[frame] = (one + other) / 2
                    } else {
                        out[frame * 2] = one
                        out[frame * 2 + 1] = other
                    }
                }
                size = count * channels
            }
        }
    }
}
