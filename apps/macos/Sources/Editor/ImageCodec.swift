import CoreGraphics
import Foundation
import ImageIO

/// Image files to and from the premultiplied RGBA8 buffers the core uses.
enum ImageCodec {
    struct Decoded {
        let rgba: Data
        let width: Int
        let height: Int
        let colorSpace: CGColorSpace
        let scale: CGFloat
    }

    enum CodecError: LocalizedError {
        case unreadable(String)
        case unwritable(String)

        var errorDescription: String? {
            switch self {
            case .unreadable(let name): return String(localized: .errorImageUnreadable(name: name))
            case .unwritable(let name): return String(localized: .errorFileNotWritten(name: name))
            }
        }
    }

    /// The scales an image may open at. The core refuses a document scale
    /// above 8 (blur and shadow sizes grow with it), so a 1200 dpi scan
    /// opens as an 8x image instead of not at all.
    static let scaleRange: ClosedRange<CGFloat> = 1...8

    /// The scale for `dpi` (144 dpi is a 2x image), within `scaleRange`.
    static func scale(dpi: Double) -> CGFloat {
        clampScale(CGFloat(dpi.isFinite ? dpi / 72 : 1).rounded())
    }

    /// `scale` within `scaleRange`; 1 when it is not a number.
    static func clampScale(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 1 }
        return min(max(scale, scaleRange.lowerBound), scaleRange.upperBound)
    }

    /// Premultiplied RGBA8 in the file's own colour space when it is an RGB
    /// space, else sRGB. Scale from the DPI (144 dpi is a 2x image).
    static func decode(url: URL) throws -> Decoded {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw CodecError.unreadable(url.lastPathComponent)
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? Double) ?? 72
        let scale = scale(dpi: dpi)
        let space: CGColorSpace
        if let own = image.colorSpace, own.model == .rgb {
            space = own
        } else {
            space = CGColorSpace(name: CGColorSpace.sRGB)!
        }
        let (width, height) = (image.width, image.height)
        guard width > 0, height > 0 else { throw CodecError.unreadable(url.lastPathComponent) }
        guard let data = premultiplied(image, in: space) else { throw CodecError.unreadable(url.lastPathComponent) }
        return Decoded(rgba: data, width: width, height: height, colorSpace: space, scale: scale)
    }

    /// `image`'s pixels as premultiplied RGBA8 in `space`, an RGB space.
    static func premultiplied(_ image: CGImage, in space: CGColorSpace) -> Data? {
        let (width, height) = (image.width, image.height)
        guard width > 0, height > 0 else { return nil }
        var data = Data(count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? data : nil
    }

    /// A CGImage over premultiplied RGBA8 `rgba` (shares the bytes).
    static func makeImage(rgba: Data, width: Int, height: Int, colorSpace: CGColorSpace) -> CGImage? {
        guard width > 0, height > 0, rgba.count == width * height * 4,
              let provider = CGDataProvider(data: rgba as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// Writes a PNG tagged with `colorSpace` and 72 × `scale` dpi. Only the
    /// pixels and those two properties are written: no other metadata.
    static func encodePNG(rgba: Data, width: Int, height: Int, colorSpace: CGColorSpace, scale: CGFloat, to url: URL) throws {
        guard let image = makeImage(rgba: rgba, width: width, height: height, colorSpace: colorSpace) else {
            throw CodecError.unwritable(url.lastPathComponent)
        }
        try ImageFileWriter.writePNG(image, scale: scale, to: url)
    }
}
