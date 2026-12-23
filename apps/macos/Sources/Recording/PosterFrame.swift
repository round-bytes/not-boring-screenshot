import AVFoundation
import CoreGraphics
import ImageIO

/// The still picture that stands for a capture on its card and in the
/// history: a recording's first frame, or the image itself.
enum PosterFrame {
    /// `maxPixels` limits the longer side, so a small picture of a large
    /// capture is not decoded in full.
    static func image(for url: URL, media: MediaType, maxPixels: Int? = nil) throws -> CGImage {
        switch media {
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            if let maxPixels { generator.maximumSize = CGSize(width: maxPixels, height: maxPixels) }
            return try generator.copyCGImage(at: .zero, actualTime: nil)
        case .image, .gif:
            var options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true]
            if let maxPixels { options[kCGImageSourceThumbnailMaxPixelSize] = max(maxPixels, 1) }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                throw CaptureError.failed("The capture file could not be read.")
            }
            return image
        }
    }
}
