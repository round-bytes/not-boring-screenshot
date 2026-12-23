import CoreImage
import CoreImage.CIFilterBuiltins

/// The soft fill behind a capture that does not cover its whole card: the
/// capture itself, scaled to cover the card, blurred and dimmed a little.
enum CardBackdrop {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// `card` is in points; the result has `card × scale` pixels.
    static func image(from image: CGImage, card: CGSize, scale: CGFloat) -> CGImage? {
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
        blur.inputImage = centred.clampedToExtent()       // no transparent fringe at the edges
        blur.radius = Float(18 * scale)
        let tone = CIFilter.colorControls()
        tone.inputImage = blur.outputImage
        // Quieter than the capture, so the capture reads as the subject.
        tone.brightness = -0.12
        tone.saturation = 0.9
        tone.contrast = 0.9
        guard let output = tone.outputImage else { return nil }
        return context.createCGImage(output, from: target)
    }
}
