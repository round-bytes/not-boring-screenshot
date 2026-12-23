import AppKit
import AVFoundation
import ImageIO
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
