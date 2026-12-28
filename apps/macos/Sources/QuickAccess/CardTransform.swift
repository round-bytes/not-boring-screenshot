import CoreGraphics
import Foundation

/// Changes to a screenshot's own pixels, from its card's menu.
enum CardTransform {
    case flipHorizontally
    /// A Retina capture at one pixel a point.
    case scaleToOneX

    /// Rewrites the capture's session file in one step, keeping its colour
    /// profile; returns the capture as it is now.
    func apply(to capture: Capture) throws -> Capture {
        let decoded = try ImageCodec.decode(url: capture.fileURL)
        let space = decoded.colorSpace
        var (width, height, scale) = (decoded.width, decoded.height, capture.scale)
        if self == .scaleToOneX, scale > 1 {
            width = max(1, Int((CGFloat(width) / scale).rounded()))
            height = max(1, Int((CGFloat(height) / scale).rounded()))
            scale = 1
        }
        guard let image = ImageCodec.makeImage(rgba: decoded.rgba, width: decoded.width, height: decoded.height, colorSpace: space),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ImageCodec.CodecError.unwritable(capture.fileURL.lastPathComponent)
        }
        context.interpolationQuality = .high
        if self == .flipHorizontally {
            context.translateBy(x: CGFloat(width), y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let changed = context.makeImage() else {
            throw ImageCodec.CodecError.unwritable(capture.fileURL.lastPathComponent)
        }
        let temporary = capture.fileURL.deletingLastPathComponent().appendingPathComponent(".new-\(UUID().uuidString).png")
        do {
            try ImageFileWriter.writePNG(changed, scale: scale, to: temporary)
            _ = try FileManager.default.replaceItemAt(capture.fileURL, withItemAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        return capture.rewritten(pixelSize: CGSize(width: width, height: height), scale: scale)
    }
}
