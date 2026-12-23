import CoreGraphics
import Foundation

/// The caller-owned pixel buffer the core renders the overlay into, and the
/// CGImage shown from it. Each render fills a fresh buffer, so a CGImage
/// already handed to a layer is never written to again.
final class OverlayBuffer {
    private(set) var image: CGImage?
    private(set) var pixelSize: (width: Int, height: Int) = (0, 0)

    /// Renders `source` (image pixels) at `width` x `height` pixels. Returns
    /// nil, and clears the image, when there is nothing to show or the core
    /// refuses.
    @discardableResult
    func render(editor: Editor, source: CGRect, width: Int, height: Int, colorSpace: CGColorSpace) -> CGImage? {
        guard width > 0, height > 0, source.width > 0, source.height > 0 else {
            image = nil
            return nil
        }
        var data = Data(count: width * height * 4)
        let viewport = FfiViewport(
            source: FfiRect(x: Float(source.minX), y: Float(source.minY), w: Float(source.width), h: Float(source.height)),
            outWidth: UInt32(width), outHeight: UInt32(height))
        do {
            try editor.renderOverlay(viewport: viewport, out: &data)
        } catch {
            image = nil
            return nil
        }
        pixelSize = (width, height)
        image = ImageCodec.makeImage(rgba: data, width: width, height: height, colorSpace: colorSpace)
        return image
    }
}
