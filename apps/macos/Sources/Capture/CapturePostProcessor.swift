import CoreGraphics

/// What happens to a capture's pixels once, as it is taken, before the
/// session file is written (Settings → Screenshots).
struct PostProcessOptions: Equatable {
    var scaleTo1x: Bool
    var convertToSRGB: Bool
    var addBorder: Bool

    static let none = PostProcessOptions(scaleTo1x: false, convertToSRGB: false, addBorder: false)
}

extension PostProcessOptions {
    init(settings: AppSettings) {
        self.init(scaleTo1x: settings.scaleRetinaTo1x, convertToSRGB: settings.convertToSRGB, addBorder: settings.addBorder)
    }
}

/// Scales a Retina capture to 1x, converts it to sRGB and draws the border.
/// Done once, so the thumbnail, editor, pin and every export agree.
enum CapturePostProcessor {
    /// The border's colour: black at 20% opacity, one pixel inside the edge.
    static let borderAlpha: CGFloat = 0.2

    static func process(_ captured: CapturedImage, _ o: PostProcessOptions) -> CapturedImage {
        let scaling = o.scaleTo1x && captured.scale > 1
        guard scaling || o.convertToSRGB || o.addBorder else { return captured }
        let source = captured.image
        let scale = scaling ? 1 : captured.scale
        let width = scaling ? max(1, Int((CGFloat(source.width) / captured.scale).rounded())) : source.width
        let height = scaling ? max(1, Int((CGFloat(source.height) / captured.scale).rounded())) : source.height
        // Drawing into an sRGB context converts the pixels; drawing into the
        // image's own space leaves them as they are.
        let space = o.convertToSRGB ? sRGB : drawableSpace(source.colorSpace)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return captured
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.interpolationQuality = .high
        ctx.setBlendMode(.copy)
        ctx.draw(source, in: rect)
        ctx.setBlendMode(.normal)
        if o.addBorder {
            ctx.setFillColor(CGColor(gray: 0, alpha: borderAlpha))
            // Four strips that do not overlap, so the corners are not darker.
            let w = CGFloat(width), h = CGFloat(height)
            ctx.fill([CGRect(x: 0, y: 0, width: w, height: 1),
                      CGRect(x: 0, y: h - 1, width: w, height: 1)])
            if h > 2 {
                ctx.fill([CGRect(x: 0, y: 1, width: 1, height: h - 2),
                          CGRect(x: w - 1, y: 1, width: 1, height: h - 2)])
            }
        }
        guard let image = ctx.makeImage() else { return captured }
        return CapturedImage(image: image, scale: scale)
    }

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    /// `space` when an 8-bit RGB bitmap can be drawn in it, else sRGB.
    static func drawableSpace(_ space: CGColorSpace?) -> CGColorSpace {
        guard let space, space.model == .rgb, space.supportsOutput else { return sRGB }
        return space
    }
}
