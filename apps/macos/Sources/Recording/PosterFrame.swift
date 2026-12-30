import AVFoundation
import CoreGraphics
import ImageIO

/// The still picture that stands for a capture on its card and in the
/// history: a recording's first frame, or the image itself.
enum PosterFrame {
    /// `part` of a capture of `pointSize`, both in the capture's points from
    /// its upper left corner, to be shown at `zoom` of its real size: with no
    /// more pixels than a display of `scale` needs. `size` is the part's.
    static func part(_ part: CGRect, of url: URL, media: MediaType, pointSize: CGSize, zoom: CGFloat,
                     scale: CGFloat) throws -> (image: CGImage, size: CGSize) {
        guard part.width > 0, part.height > 0 else { return (try image(for: url, media: media, maxPixels: 1), pointSize) }
        let longest = Int((max(pointSize.width, pointSize.height) * zoom * scale).rounded(.up))
        let whole = try image(for: url, media: media, maxPixels: max(longest, 1))
        guard part.size != pointSize else { return (whole, pointSize) }
        let width = max((CGFloat(whole.width) * part.width / pointSize.width).rounded(), 1)
        let height = max((CGFloat(whole.height) * part.height / pointSize.height).rounded(), 1)
        let x = (CGFloat(whole.width) * part.minX / pointSize.width).rounded(), y = (CGFloat(whole.height) * part.minY / pointSize.height).rounded()
        // Drawn anew: a piece cut from an image keeps all of it in memory.
        guard let piece = whole.cropping(to: CGRect(x: x, y: y, width: width, height: height)),
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CapturePostProcessor.drawableSpace(whole.colorSpace),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (whole, pointSize) }
        context.draw(piece, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (context.makeImage() ?? piece, part.size)
    }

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
                throw CaptureError.failed(String(localized: .errorCaptureFileUnreadable))
            }
            return image
        }
    }
}
