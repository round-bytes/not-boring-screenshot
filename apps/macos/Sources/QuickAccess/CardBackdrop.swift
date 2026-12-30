import CoreImage
import CoreImage.CIFilterBuiltins

/// A blurred copy of a capture that covers its card: under the buttons while
/// the pointer is on the card, and under an upload's status.
enum CardBackdrop {
    enum Look {
        /// Under the buttons: whatever the capture, one middle grey tinted with
        /// its colours, so that the buttons and their ink always read.
        case hover
        /// Under an upload's status, which dims it further.
        case status

        /// In points.
        var blurRadius: CGFloat {
            switch self {
            case .hover: 7
            case .status: 18
            }
        }
    }

    /// Works on the colours as they are stored, as the numbers below mean.
    private static let context = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    /// The grey under the buttons, and how much of its colour, but none of its
    /// light, the capture keeps there.
    static let hoverGrey: CGFloat = 0.49
    private static let hoverColour: CGFloat = 0.55

    /// `card` is in points; the result has `card × scale` pixels.
    static func image(from image: CGImage, card: CGSize, scale: CGFloat, look: Look) -> CGImage? {
        let target = CGRect(x: 0, y: 0, width: (card.width * scale).rounded(), height: (card.height * scale).rounded())
        guard image.width > 0, image.height > 0, target.width > 0, target.height > 0 else { return nil }
        let fill = max(target.width / CGFloat(image.width), target.height / CGFloat(image.height))
        let scaled = CIImage(cgImage: image)
            .transformed(by: CGAffineTransform(scaleX: fill, y: fill))
        // Centre the covering image on the card.
        let centred = scaled.transformed(by: CGAffineTransform(
            translationX: (target.width - scaled.extent.width) / 2 - scaled.extent.minX,
            y: (target.height - scaled.extent.height) / 2 - scaled.extent.minY))

        let blur = CIFilter.gaussianBlur()
        // Cut to the card first: what is over its edges does not bleed in, and
        // there is no transparent fringe.
        blur.inputImage = centred.cropped(to: target).clampedToExtent()
        blur.radius = Float(look.blurRadius * scale)
        guard let blurred = blur.outputImage, let output = toned(blurred, look) else { return nil }
        return context.createCGImage(output, from: target)
    }

    private static func toned(_ image: CIImage, _ look: Look) -> CIImage? {
        switch look {
        case .status:
            let tone = CIFilter.colorControls()
            tone.inputImage = image
            // Quieter than the capture itself.
            tone.brightness = -0.12
            tone.saturation = 0.9
            tone.contrast = 0.9
            return tone.outputImage
        case .hover:
            // Each channel: grey + colour · (channel − luma).
            let luma: [CGFloat] = [0.2126, 0.7152, 0.0722]
            func row(_ channel: Int) -> CIVector {
                let parts = luma.enumerated().map { (($0 == channel ? 1 : 0) - $1) * hoverColour }
                return CIVector(x: parts[0], y: parts[1], z: parts[2], w: 0)
            }
            let tone = CIFilter.colorMatrix()
            tone.inputImage = image
            tone.rVector = row(0)
            tone.gVector = row(1)
            tone.bVector = row(2)
            // Opaque, also under a window's rounded corners.
            tone.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
            tone.biasVector = CIVector(x: hoverGrey, y: hoverGrey, z: hoverGrey, w: 1)
            return tone.outputImage
        }
    }
}
