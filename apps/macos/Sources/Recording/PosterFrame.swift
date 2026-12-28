import AVFoundation
import CoreGraphics
import ImageIO

/// The still picture that stands for a capture on its card and in the
/// history: a recording's first frame, or the image itself.
enum PosterFrame {
    /// What a card of the size `card` shows of a capture: all of it or, when
    /// it is very long, its start, with no more pixels than a display of
    /// `scale` needs. `size` is that of the part, in the capture's points.
    static func card(for url: URL, media: MediaType, pointSize: CGSize, in card: CGSize, scale: CGFloat) throws -> (image: CGImage, size: CGSize) {
        let part = OverlayLayout.visiblePart(of: pointSize, in: card), shown = OverlayLayout.imageFrame(for: part, in: card).size
        guard part.width > 0, part.height > 0 else { return (try image(for: url, media: media, maxPixels: 1), pointSize) }
        let zoom = shown.width / part.width
        let longest = Int((max(pointSize.width, pointSize.height) * zoom * scale).rounded(.up))
        let whole = try image(for: url, media: media, maxPixels: max(longest, 1))
        guard part != pointSize else { return (whole, pointSize) }
        let width = max((CGFloat(whole.width) * part.width / pointSize.width).rounded(), 1)
        let height = max((CGFloat(whole.height) * part.height / pointSize.height).rounded(), 1)
        // Drawn anew: a piece cut from an image keeps all of it in memory.
        guard let piece = whole.cropping(to: CGRect(x: 0, y: 0, width: width, height: height)),
              let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CapturePostProcessor.drawableSpace(whole.colorSpace),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (whole, pointSize) }
        context.draw(piece, in: CGRect(x: 0, y: 0, width: width, height: height))
        return (context.makeImage() ?? piece, part)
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
