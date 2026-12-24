import AVFoundation
import CoreImage
import os

/// Makes a GIF from a movie, picture by picture: the memory it takes does
/// not grow with the length.
enum GIFEncoder {
    /// Writes `url`, or nothing at all: it is there once it is complete, and
    /// not after an error or when the task was cancelled. `progress` goes
    /// from 0 to 1, on a thread of its own.
    static func encode(movie: URL, to url: URL, _ options: GIFOptions, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: movie)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MovieWriter.Failure.nothingRecorded }
        let movieSize = try await track.load(.naturalSize), length = try await asset.load(.duration).seconds
        let isCancelled = OSAllocatedUnfairLock(initialState: false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                queue.async {
                    done.resume(with: Result {
                        try write(asset, track, to: url, size: options.size(for: movieSize), length: length, options) { step in
                            if isCancelled.withLock({ $0 }) { throw CancellationError() }
                            progress(step)
                        }
                    })
                }
            }
        } onCancel: {
            isCancelled.withLock { $0 = true }
        }
    }

    /// It takes a while: not on a thread others wait for.
    private static let queue = DispatchQueue(label: "com.roundbytes.notboringscreenshot.gif", qos: .utility)

    private static func write(_ asset: AVAsset, _ track: AVAssetTrack, to url: URL, size: CGSize, length: Double, _ options: GIFOptions,
                              step: (Double) throws -> Void) throws {
        let files = FileManager.default
        // The app may end before it is complete: then this is not taken for
        // a GIF.
        let part = url.appendingPathExtension("part")
        guard files.createFile(atPath: part.path, contents: nil) else { throw CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]) }
        do {
            let file = try FileHandle(forWritingTo: part)
            defer { try? file.close() }
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ])
            output.alwaysCopiesSampleData = false
            reader.add(output)
            guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
            let pictures = Pictures(size: size)
            let gif = try GifWriterHandle(width: UInt32(size.width), height: UInt32(size.height), fps: UInt32(max(options.fps, 1)),
                                          colors: UInt32(options.colors), dithers: options.dithers, optimizes: options.optimizes)
            try step(0)
            while try autoreleasepool(invoking: {
                guard let sample = output.copyNextSampleBuffer() else { return false }
                guard let picture = CMSampleBufferGetImageBuffer(sample) else { return true }
                let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
                try file.write(contentsOf: gif.push(bgra: pictures.pixels(of: picture), time: time))
                try step(min(max(time / max(length, .leastNonzeroMagnitude), 0), 1))
                return true
            }) {}
            guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadUnknown) }
            try file.write(contentsOf: gif.finish(end: length))
            try step(1)
            try? files.removeItem(at: url)
            try files.moveItem(at: part, to: url)
        } catch {
            try? files.removeItem(at: part)
            throw error
        }
    }
}

/// A movie's pictures at the size and in the colours of a GIF.
private final class Pictures {
    private let size: CGSize
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var data: Data
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    init(size: CGSize) {
        self.size = size
        data = Data(count: Int(size.width) * Int(size.height) * 4)
    }

    /// BGRA, rows without padding. The colours are the screen's again: a
    /// movie writes the same ones with other numbers.
    func pixels(of buffer: CVPixelBuffer) -> Data {
        var image = CIImage(cvPixelBuffer: buffer)
        let old = image.extent.size
        if old != size {
            // Repeated past its edges, which would fade out otherwise.
            image = image.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: size.height / old.height, kCIInputAspectRatioKey: (size.width / old.width) / (size.height / old.height),
            ])
        }
        let bounds = CGRect(origin: .zero, size: size), row = Int(size.width) * 4
        data.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: row, bounds: bounds, format: .BGRA8, colorSpace: Self.sRGB)
        }
        return data
    }
}
