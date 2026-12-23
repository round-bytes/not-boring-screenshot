import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The file format pixels leave the app in (Save, Save As, drag-out, the
/// file on the clipboard, upload). A screenshot's session file is always PNG.
enum ExportFormat: String, CaseIterable {
    case png, jpeg, heic

    var title: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        }
    }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        }
    }

    /// For uploads.
    var mimeType: String {
        switch self {
        case .png: return "image/png"
        case .jpeg: return "image/jpeg"
        case .heic: return "image/heic"
        }
    }

    /// The format a file name's extension names, if it is one of ours
    /// ("jpeg" counts as JPEG too).
    init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic": self = .heic
        default: return nil
        }
    }

    /// JPEG and HEIC quality.
    static let lossyQuality = 0.9

    /// Encodes `image` with DPI metadata of 72 × `scale`, so other apps show
    /// it at its point size. JPEG has no transparency: transparent pixels are
    /// composited onto white. PNG and HEIC keep the alpha channel.
    static func encode(_ image: CGImage, scale: CGFloat, as format: ExportFormat) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            throw CaptureError.failed("\(format.title) files cannot be written on this Mac.")
        }
        let dpi = Double(72 * max(scale, 1))
        var properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        var pixels = image
        switch format {
        case .png:
            break
        case .jpeg:
            properties[kCGImageDestinationLossyCompressionQuality] = lossyQuality
            pixels = try flattenedOntoWhite(image)
        case .heic:
            properties[kCGImageDestinationLossyCompressionQuality] = lossyQuality
        }
        CGImageDestinationAddImage(destination, pixels, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.failed("The capture could not be encoded as \(format.title).")
        }
        return data as Data
    }

    /// Reads the image file at `url` (a session PNG) and encodes it as
    /// `format`, keeping its scale.
    static func encodeFile(at url: URL, scale: CGFloat, as format: ExportFormat) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CaptureError.failed("The capture file could not be read.")
        }
        return try encode(image, scale: scale, as: format)
    }

    /// Writes the capture file at `source` to `destination` as `format`: a
    /// byte copy for PNG (the session file already is one) and without a
    /// format (a recording), else re-encoded.
    static func export(_ source: URL, scale: CGFloat, as format: ExportFormat?, to destination: URL,
                       fileManager: FileManager = .default) throws {
        guard let format, format != .png else { return try fileManager.copyItem(at: source, to: destination) }
        try encodeFile(at: source, scale: scale, as: format).write(to: destination, options: .withoutOverwriting)
    }

    /// The image on an opaque white background, in its own colour space when
    /// that can be drawn into, else sRGB.
    private static func flattenedOntoWhite(_ image: CGImage) throws -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let space = CapturePostProcessor.drawableSpace(image.colorSpace)
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CaptureError.failed("The capture could not be prepared for JPEG.")
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        guard let flat = ctx.makeImage() else { throw CaptureError.failed("The capture could not be prepared for JPEG.") }
        return flat
    }
}
