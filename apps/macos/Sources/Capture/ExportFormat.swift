import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The file format pixels leave the app in (Save, Save As, drag-out, the
/// file on the clipboard, upload). A screenshot's session file is always PNG.
enum ExportFormat: String, CaseIterable {
    case png, jpeg, heic, webp

    var title: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        case .heic: return "heic"
        case .webp: return "webp"
        }
    }

    var utType: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .webp: return .webP
        }
    }

    /// For uploads.
    var mimeType: String {
        switch self {
        case .png: return "image/png"
        case .jpeg: return "image/jpeg"
        case .heic: return "image/heic"
        case .webp: return "image/webp"
        }
    }

    /// The format a file name's extension names, if it is one of ours
    /// ("jpeg" counts as JPEG too).
    init?(fileExtension ext: String) {
        switch ext.lowercased() {
        case "png": self = .png
        case "jpg", "jpeg": self = .jpeg
        case "heic": self = .heic
        case "webp": self = .webp
        default: return nil
        }
    }

    /// The longest side a WebP file can have, in pixels.
    static let webPMaxSide: CGFloat = 16_383

    /// The format a picture of `size` leaves the app in when this one is
    /// chosen: PNG for one too long for WebP, as a scrolling capture can be.
    func fitting(_ size: CGSize) -> ExportFormat {
        self == .webp && max(size.width, size.height) > Self.webPMaxSide ? .png : self
    }

    /// JPEG, HEIC and WebP quality.
    static let lossyQuality = 0.9

    /// Encodes `image` with DPI metadata of 72 × `scale`, so other apps show
    /// it at its point size. JPEG has no transparency: transparent pixels are
    /// composited onto white. PNG, HEIC and WebP keep the alpha channel.
    /// macOS cannot write WebP, so the core does.
    static func encode(_ image: CGImage, scale: CGFloat, as format: ExportFormat, quality: Double = lossyQuality) throws -> Data {
        if format == .webp { return try webP(image, scale: scale, quality: quality) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else {
            throw CaptureError.failed(String(localized: .errorFormatUnwritable(format: format.title)))
        }
        let dpi = Double(72 * max(scale, 1))
        var properties: [CFString: Any] = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi]
        var pixels = image
        switch format {
        case .png:
            break
        case .jpeg:
            properties[kCGImageDestinationLossyCompressionQuality] = quality
            pixels = try flattenedOntoWhite(image)
        case .heic:
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        case .webp:
            break                                               // returned above
        }
        CGImageDestinationAddImage(destination, pixels, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.failed(String(localized: .errorCaptureNotEncoded(format: format.title)))
        }
        return data as Data
    }

    private static func webP(_ image: CGImage, scale: CGFloat, quality: Double) throws -> Data {
        let space = CapturePostProcessor.drawableSpace(image.colorSpace)
        guard let pixels = ImageCodec.premultiplied(image, in: space) else {
            throw CaptureError.failed(String(localized: .errorCaptureNotEncoded(format: ExportFormat.webp.title)))
        }
        do {
            return try encodeWebp(rgba: pixels, width: UInt32(image.width), height: UInt32(image.height),
                                  icc: space.copyICCData() as Data? ?? Data(), dpi: Double(72 * max(scale, 1)),
                                  quality: UInt8(quality * 100))
        } catch {
            // A WebP side ends at 16,383 pixels, which a long capture passes.
            throw CaptureError.failed(String(localized: .errorCaptureNotEncoded(format: ExportFormat.webp.title)))
        }
    }

    /// Reads the image file at `url` (a session PNG) and encodes it as
    /// `format`, keeping its scale.
    static func encodeFile(at url: URL, scale: CGFloat, as format: ExportFormat, quality: Double = lossyQuality) throws -> Data {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CaptureError.failed(String(localized: .errorCaptureFileUnreadable))
        }
        return try encode(image, scale: scale, as: format, quality: quality)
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
            throw CaptureError.failed(String(localized: .errorJpegNotPrepared))
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        guard let flat = ctx.makeImage() else { throw CaptureError.failed(String(localized: .errorJpegNotPrepared)) }
        return flat
    }
}
