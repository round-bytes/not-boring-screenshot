import AppKit
import AVFoundation
import CoreImage

/// The pointer drawn into a recording that was made without it.
struct PointerImage {
    let image: CIImage
    /// Where the pointer points, in the image's pixels from its upper left.
    let hotSpot: CGPoint

    /// Where nobody knew what it looked like: the system's arrow at `scale` pixels for each of its points.
    @MainActor
    static func arrow(scale: CGFloat) -> PointerImage? {
        let arrow = NSCursor.arrow
        var rect = CGRect(origin: .zero, size: CGSize(width: arrow.image.size.width * scale, height: arrow.image.size.height * scale))
        guard let image = arrow.image.cgImage(forProposedRect: &rect, context: nil, hints: nil), arrow.image.size.width > 0 else { return nil }
        let pixels = CGFloat(image.width) / arrow.image.size.width
        let ciImage = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: scale / pixels, y: scale / pixels))
        return PointerImage(image: ciImage, hotSpot: CGPoint(x: arrow.hotSpot.x * scale, y: arrow.hotSpot.y * scale))
    }
}

/// A recording made without the pointer, so that it can be drawn afterwards:
/// the take is kept beside the movie that has the pointer drawn in.
enum PointerTake {
    static func url(beside movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("take.mp4") }

    static func exists(beside movie: URL) -> Bool { FileManager.default.fileExists(atPath: url(beside: movie).path) }

    /// Makes `movie` the take with the pointer drawn in. On failure `movie`
    /// is left as it was.
    static func draw(into movie: URL, track: ClickTrack) async throws {
        let take = url(beside: movie)
        try FileManager.default.moveItem(at: movie, to: take)
        do {
            let duration = try await AVURLAsset(url: take).load(.duration)
            try await StyledExporter.export(take, range: CMTimeRange(start: .zero, duration: duration), muteAudio: false,
                                            style: .pointerOnly, track: track, to: movie)
        } catch {
            try? FileManager.default.removeItem(at: movie)
            try? FileManager.default.moveItem(at: take, to: movie)
            throw error
        }
    }
}
