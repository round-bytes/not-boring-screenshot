import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Encodes captures with ImageIO, which embeds the image's colour profile.
enum ImageFileWriter {
    /// Writes `image` as a PNG with DPI metadata of 72 × `scale` (144 for a
    /// Retina capture), so other apps show it at its point size.
    static func writePNG(_ image: CGImage, scale: CGFloat, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw CaptureError.failed(String(localized: .errorFileNotCreated(name: url.lastPathComponent)))
        }
        let dpi = Double(72 * max(scale, 1))
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.failed(String(localized: .errorCouldNotWrite(name: url.lastPathComponent)))
        }
    }
}
