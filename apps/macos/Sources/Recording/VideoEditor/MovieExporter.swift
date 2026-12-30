import AVFoundation

/// Writes a part of a recording to a file of its own.
///
/// The pictures are copied as they are when the one that shows at the start
/// is a key frame. Any other needs the ones before it: copied, they would
/// come along, hidden but there, and what was cut may be the very thing that
/// nobody should see. Then all are encoded anew. Sound is always copied, each
/// source in its own track.
enum MovieExporter {
    /// `destination` must not exist. Cancelling the task ends it with a
    /// `CancellationError`; no file is left then, nor after a failure.
    /// `progress` goes from 0 to 1, on any thread.
    /// With a `composition` the pictures are drawn through it.
    static func export(_ source: URL, range: CMTimeRange, muteAudio: Bool, to destination: URL,
                       options: ExportOptions = ExportOptions(), composition: AVVideoComposition? = nil,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let asset = AVURLAsset(url: source)
        let range = range.intersection(CMTimeRange(start: .zero, duration: try await asset.load(.duration)))
        guard let pictures = try await asset.loadTracks(withMediaType: .video).first, range.duration > .zero else {
            throw MovieWriter.Failure.nothingRecorded
        }
        let sounds = muteAudio ? [] : try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: destination, fileType: .mp4)
        reader.timeRange = range
        writer.movieTimeScale = MovieWriter.timescale
        var strands = [try await strand(ofPictures: pictures, in: range, options: options, composition: composition, from: reader, to: writer)]
        if options.changesSound, !sounds.isEmpty {
            strands.append(try strand(mixing: sounds, options: options, from: reader, to: writer))
        } else {
            for sound in sounds { strands.append(try await strand(copying: sound, from: reader, to: writer)) }
        }

        guard writer.startWriting() else { throw writer.error ?? MovieWriter.Failure.unsupported }
        do {
            guard reader.startReading() else { throw reader.error ?? MovieWriter.Failure.unsupported }
            writer.startSession(atSourceTime: range.start)
            try await move(strands, in: range, from: reader, to: writer, progress)
            writer.endSession(atSourceTime: range.end)
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? MovieWriter.Failure.unsupported }
        } catch {
            reader.cancelReading()
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }

    /// Puts every sound of `movie` on one track, in place; the pictures are
    /// copied. A failure leaves the movie as it was.
    static func mergeSound(in movie: URL, isMono: Bool) async throws {
        let made = movie.appendingPathExtension("merged.mp4")
        let length = try await AVURLAsset(url: movie).load(.duration)
        try await export(movie, range: CMTimeRange(start: .zero, duration: length), muteAudio: false, to: made,
                         options: ExportOptions(isMono: isMono, mergesSound: true))
        do {
            _ = try FileManager.default.replaceItemAt(movie, withItemAt: made)
        } catch {
            try? FileManager.default.removeItem(at: made)
            throw error
        }
    }

    /// One track on its way from the recording to the new file.
    private struct Strand {
        let output: AVAssetReaderOutput
        let input: AVAssetWriterInput
    }

    private static func strand(ofPictures track: AVAssetTrack, in range: CMTimeRange, options: ExportOptions,
                               composition: AVVideoComposition?, from reader: AVAssetReader, to writer: AVAssetWriter) async throws -> Strand {
        let first = track.makeSampleCursor(presentationTimeStamp: range.start)
        if composition == nil, !options.changesPictures, first?.currentSampleSyncInfo.sampleIsFullSync.boolValue == true {
            return try await strand(copying: track, from: reader, to: writer)
        }
        let (formats, transform, shortest) = try await track.load(.formatDescriptions, .preferredTransform, .minFrameDuration)
        guard let format = formats.first else { throw MovieWriter.Failure.nothingRecorded }
        let own = CMVideoFormatDescriptionGetDimensions(format)
        let size = composition?.renderSize ?? CGSize(width: Int(own.width), height: Int(own.height))
        // As fast as it gets anywhere: over a still screen the average says
        // little about the rest.
        let shortestShown = composition?.frameDuration ?? shortest
        let fps = shortestShown.isNumeric && shortestShown > .zero ? Int((1 / shortestShown.seconds).rounded()) : 60
        var settings = MovieWriter.pictureSettings(size: options.size(for: size), fps: min(max(fps, 1), 60))
        if options.quality != .maximum, var compression = settings[AVVideoCompressionPropertiesKey] as? [String: Any],
           let rate = compression[AVVideoAverageBitRateKey] as? Double {
            compression[AVVideoAverageBitRateKey] = rate * options.quality.rate
            settings[AVVideoCompressionPropertiesKey] = compression
        }
        // The shape is the same but for the rounding to even sides, which
        // would show as a black line.
        settings[AVVideoScalingModeKey] = AVVideoScalingModeResize
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw MovieWriter.Failure.unsupported }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.transform = transform
        input.mediaTimeScale = MovieWriter.timescale
        let pixels = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        guard let composition else {
            return try strand(AVAssetReaderTrackOutput(track: track, outputSettings: pixels), input, from: reader, to: writer)
        }
        let drawn = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: pixels)
        drawn.videoComposition = composition
        return try strand(drawn, input, from: reader, to: writer)
    }

    /// All the sounds as one, at the chosen volume; one above 1 makes them
    /// louder, and what gets too loud is cut off at the loudest there is.
    private static func strand(mixing tracks: [AVAssetTrack], options: ExportOptions, from reader: AVAssetReader,
                               to writer: AVAssetWriter) throws -> Strand {
        let channels = options.isMono ? 1 : 2, rate = 48_000
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: channels, AVSampleRateKey: rate, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        output.audioMix = mix(of: tracks, volume: options.volume)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: channels, AVSampleRateKey: rate,
            AVEncoderBitRateKey: options.soundRate,
        ])
        return try strand(output, input, from: reader, to: writer)
    }

    static func mix(of tracks: [AVAssetTrack], volume: Double) -> AVAudioMix {
        let mix = AVMutableAudioMix()
        mix.inputParameters = tracks.map {
            let parameters = AVMutableAudioMixInputParameters(track: $0)
            parameters.setVolume(Float(volume), at: .zero)
            return parameters
        }
        return mix
    }

    private static func strand(copying track: AVAssetTrack, from reader: AVAssetReader, to writer: AVAssetWriter) async throws -> Strand {
        let (formats, transform, scale) = try await track.load(.formatDescriptions, .preferredTransform, .naturalTimeScale)
        let input = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: nil, sourceFormatHint: formats.first)
        if track.mediaType == .video {
            input.transform = transform
            input.mediaTimeScale = scale
        }
        return try strand(AVAssetReaderTrackOutput(track: track, outputSettings: nil), input, from: reader, to: writer)
    }

    private static func strand(_ output: AVAssetReaderOutput, _ input: AVAssetWriterInput, from reader: AVAssetReader,
                               to writer: AVAssetWriter) throws -> Strand {
        output.alwaysCopiesSampleData = false
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else { throw MovieWriter.Failure.unsupported }
        reader.add(output)
        writer.add(input)
        return Strand(output: output, input: input)
    }

    /// Takes a sample at a time from each, as the writer has room for it.
    private static func move(_ strands: [Strand], in range: CMTimeRange, from reader: AVAssetReader, to writer: AVAssetWriter,
                             _ progress: (Double) -> Void) async throws {
        var open = strands, told = -1.0
        while !open.isEmpty {
            try Task.checkCancellation()
            guard writer.status == .writing else { throw writer.error ?? MovieWriter.Failure.unsupported }
            let ready = open.filter(\.input.isReadyForMoreMediaData)
            for strand in ready {
                let time: CMTime? = try autoreleasepool {
                    guard let sample = strand.output.copyNextSampleBuffer() else {
                        strand.input.markAsFinished()
                        open.removeAll { $0.input === strand.input }
                        return nil
                    }
                    let isPicture = strand.input.mediaType == .video
                    guard strand.input.append(isPicture ? try sample.starting(noEarlierThan: range.start) : sample) else {
                        throw writer.error ?? MovieWriter.Failure.unsupported
                    }
                    return isPicture ? CMSampleBufferGetPresentationTimeStamp(sample) : nil
                }
                let done = time.map { ($0 - range.start).seconds / range.duration.seconds } ?? told
                if done - told >= 0.01 {
                    told = done
                    progress(min(max(done, 0), 1))
                }
            }
            if ready.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        }
        guard reader.status == .completed else { throw reader.error ?? MovieWriter.Failure.unsupported }
        progress(1)
    }
}

private extension CMSampleBuffer {
    /// The picture that shows at `start` came before it: it starts there.
    func starting(noEarlierThan start: CMTime) throws -> CMSampleBuffer {
        let time = CMSampleBufferGetPresentationTimeStamp(self), length = CMSampleBufferGetDuration(self)
        guard time < start else { return self }
        var timing = CMSampleTimingInfo(duration: length.isNumeric ? CMTimeMaximum(time + length - start, .zero) : length, presentationTimeStamp: start,
                                        decodeTimeStamp: CMSampleBufferGetDecodeTimeStamp(self).isNumeric ? start : .invalid)
        var made: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: self, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &made)
        guard let made else { throw MovieWriter.Failure.unsupported }
        return made
    }
}
