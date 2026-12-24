import AppKit
import AVFoundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import XCTest
@testable import NotBoringScreenshot

/// Made-up pictures for the recording tests: nothing here records anything.
enum TestMedia {
    struct Tone: Equatable {
        var red: UInt8, green: UInt8, blue: UInt8
        static let warm = Tone(red: 200, green: 60, blue: 40)
        static let cool = Tone(red: 30, green: 90, blue: 190)
        static let grey = Tone(red: 120, green: 120, blue: 120)
    }

    /// One colour, marked sRGB as the screen's frames are.
    static func pixelBuffer(width: Int, height: Int, tone: Tone = .grey) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(buffer)), row = CVPixelBufferGetBytesPerRow(buffer)
        var pixel: [UInt8] = [tone.blue, tone.green, tone.red, 255]
        memset_pattern4(base, &pixel, row * height)
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CGColorSpace(name: CGColorSpace.sRGB)!, .shouldPropagate)
        return buffer
    }

    /// A movie of one-colour frames.
    static func writeMovie(to url: URL, tones: [Tone], width: Int = 320, height: Int = 180, fps: Int32 = 10) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        input.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for (index, tone) in tones.enumerated() {
            for _ in 0..<2000 where !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            adaptor.append(try pixelBuffer(width: width, height: height, tone: tone), withPresentationTime: CMTime(value: Int64(index), timescale: fps))
        }
        writer.endSession(atSourceTime: CMTime(value: Int64(tones.count), timescale: fps))
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
    }

    static func writeGIF(to url: URL, tones: [Tone], width: Int = 32, height: Int = 18) throws {
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, tones.count, nil))
        for tone in tones {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.setFillColor(CGColor(srgbRed: CGFloat(tone.red) / 255, green: CGFloat(tone.green) / 255, blue: CGFloat(tone.blue) / 255, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        }
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    /// The colour in the middle of a picture.
    static func tone(of image: CGImage) throws -> Tone {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return Tone(red: pixel[0], green: pixel[1], blue: pixel[2])
    }

    static func assertTone(_ image: CGImage, _ expected: Tone, within tolerance: Int = 8, file: StaticString = #filePath, line: UInt = #line) throws {
        let found = try tone(of: image)
        for (a, b) in [(found.red, expected.red), (found.green, expected.green), (found.blue, expected.blue)] {
            XCTAssertLessThanOrEqual(abs(Int(a) - Int(b)), tolerance, "\(found) is not \(expected)", file: file, line: line)
        }
    }
}

extension TestMedia {
    /// A frame as the screen's stream delivers it.
    static func frame(_ buffer: CVPixelBuffer, at time: CMTime, status: SCFrameStatus = .complete) throws -> CMSampleBuffer {
        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var made: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing,
                                                 sampleBufferOut: &made)
        let sample = try XCTUnwrap(made)
        let attachments = try XCTUnwrap(CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary])
        attachments.first?[SCStreamFrameInfo.status.rawValue] = status.rawValue
        return sample
    }

    /// `frames` of stereo sound as ScreenCaptureKit delivers it: 48 kHz,
    /// 32-bit float, a buffer per channel.
    static func sound(at time: CMTime, frames: Int = 960, level: Float) throws -> CMSampleBuffer {
        try sound(at: time, channels: [[Float](repeating: level, count: frames), [Float](repeating: level, count: frames)])
    }

    static func sound(at time: CMTime, channels: [[Float]]) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: AVAudioChannelCount(channels.count),
                                                 interleaved: false))
        let frames = channels[0].count
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        pcm.frameLength = AVAudioFrameCount(frames)
        for (index, channel) in channels.enumerated() {
            for (i, value) in channel.enumerated() { pcm.floatChannelData![index][i] = value }
        }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: time, decodeTimeStamp: .invalid)
        var made: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                             formatDescription: format.formatDescription, sampleCount: frames, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                             sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &made)
        let sample = try XCTUnwrap(made)
        let status = CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
                                                                    bufferList: pcm.audioBufferList)
        guard status == noErr else { throw CocoaError(.fileWriteUnknown) }
        return sample
    }

    /// The sound of each of a movie's audio tracks, decoded, one array per
    /// channel.
    static func sound(of url: URL) async throws -> [[[Float]]] {
        let asset = AVURLAsset(url: url)
        return try await asset.loadTracks(withMediaType: .audio).map { try decode($0, of: asset) }
    }

    private static func decode(_ track: AVAssetTrack, of asset: AVAsset) throws -> [[Float]] {
        let description = try XCTUnwrap((track.formatDescriptions as? [CMFormatDescription])?.first)
        let channels = Int(try XCTUnwrap(CMAudioFormatDescriptionGetStreamBasicDescription(description)).pointee.mChannelsPerFrame)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        reader.startReading()
        var found = [[Float]](repeating: [], count: channels)
        while let sample = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(sample) {
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: values.count * 4, destination: &values)
            for (index, value) in values.enumerated() { found[index % channels].append(value) }
        }
        return found
    }

    /// The times and tones of a movie's frames.
    static func frames(of url: URL) async throws -> [(time: TimeInterval, tone: Tone)] {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        reader.startReading()
        var found: [(TimeInterval, Tone)] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            let row = CVPixelBufferGetBytesPerRow(buffer), y = CVPixelBufferGetHeight(buffer) / 2, x = CVPixelBufferGetWidth(buffer) / 2
            let pixel = CVPixelBufferGetBaseAddress(buffer)!.advanced(by: y * row + x * 4).assumingMemoryBound(to: UInt8.self)
            found.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds, Tone(red: pixel[2], green: pixel[1], blue: pixel[0])))
            CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        }
        return found
    }
}

extension TestMedia {
    /// Records pictures at their times, and sounds by the level they have
    /// from a time on, as the app does: a key frame comes every 2 seconds.
    static func film(to url: URL, _ pictures: [(at: Double, tone: Tone)], seconds: Double, sounds: [SoundSource: [(from: Double, level: Float)]] = [:],
                     size: CGSize = CGSize(width: 320, height: 180)) async throws {
        let clock = TestClock(100)
        let writer = try MovieWriter(url: url, size: size, fps: 30, sounds: Array(sounds.keys), now: { clock.now })
        var waiting = pictures[...]
        for step in 0..<Int((seconds * 50).rounded()) {
            let time = Double(step) / 50
            for _ in 0..<3000 where !writer.isReady { try await Task.sleep(for: .milliseconds(1)) }
            while let next = waiting.first, next.at <= time + 0.001 {
                writer.append(video: try frame(try pixelBuffer(width: Int(size.width), height: Int(size.height), tone: next.tone), at: clock.now))
                waiting.removeFirst()
            }
            for (source, levels) in sounds {
                let level = levels.last { $0.from <= time + 0.001 }?.level ?? 0
                let wave = (0..<960).map { level * sinf(Float($0) * 2 * .pi * 500 / 48000) }
                writer.append(audio: try sound(at: clock.now, channels: [wave, wave]), from: source)
            }
            clock.advance(0.02)
        }
        _ = try await writer.finish()
    }
}

/// A clock that stands still until it is moved.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: Double
    init(_ seconds: Double = 100) { self.seconds = seconds }
    /// Rounded: steps that add up to a second are a second.
    var now: CMTime { lock.withLock { CMTime(value: Int64((seconds * 90000).rounded()), timescale: 90000) } }
    func advance(_ by: Double) { lock.withLock { seconds += by } }
}
