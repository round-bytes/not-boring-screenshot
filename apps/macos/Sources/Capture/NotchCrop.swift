import AppKit
import CoreGraphics

/// A full-screen app on a display with a camera housing leaves a black strip
/// beside it. A full-screen capture cuts that strip off.
enum NotchCrop {
    /// The height, in points, of the housing on `display`; 0 without one.
    @MainActor static func inset(of display: CGDirectDisplayID) -> CGFloat {
        NSScreen.screens.first { $0.displayID == display }?.safeAreaInsets.top ?? 0
    }

    /// `captured` without its top `inset` points when every pixel there is
    /// black. With the menu bar showing, the strip is not black and stays.
    static func apply(_ captured: CapturedImage, inset: CGFloat) -> CapturedImage {
        let rows = Int((inset * captured.scale).rounded())
        let image = captured.image
        guard rows > 0, rows < image.height, isBlack(image, rows: rows),
              let cropped = image.cropping(to: CGRect(x: 0, y: rows, width: image.width, height: image.height - rows)) else {
            return captured
        }
        return CapturedImage(image: cropped, scale: captured.scale)
    }

    private static func isBlack(_ image: CGImage, rows: Int) -> Bool {
        guard let strip = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: rows)),
              let context = CGContext(data: nil, width: strip.width, height: strip.height, bitsPerComponent: 8,
                                      bytesPerRow: strip.width * 4, space: CapturePostProcessor.drawableSpace(image.colorSpace),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(strip, in: CGRect(x: 0, y: 0, width: strip.width, height: strip.height))
        guard let data = context.data else { return false }
        let bytes = data.bindMemory(to: UInt8.self, capacity: strip.width * strip.height * 4)
        for pixel in 0..<(strip.width * strip.height) {
            let at = pixel * 4
            if bytes[at] > 1 || bytes[at + 1] > 1 || bytes[at + 2] > 1 { return false }
        }
        return true
    }
}
