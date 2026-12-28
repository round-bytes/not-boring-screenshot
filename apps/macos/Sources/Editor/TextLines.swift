import CoreGraphics
import Vision

/// Finds where the lines of text are on a picture, for the highlighter.
protocol TextLineFinding: Sendable {
    /// One rectangle a line, in pixels from the top left.
    func lines(in image: CGImage) async -> [CGRect]
}

/// The system's recogniser. It runs on this Mac, and only the places are
/// kept, not the words.
struct VisionTextLineFinder: TextLineFinding {
    func lines(in image: CGImage) async -> [CGRect] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(cgImage: image).perform([request])
            return (request.results ?? []).map { Self.pixels($0.boundingBox, width: image.width, height: image.height) }
        }.value
    }

    /// Vision's rectangle, in fractions from the bottom left, as pixels from
    /// the top left.
    static func pixels(_ box: CGRect, width: Int, height: Int) -> CGRect {
        let (w, h) = (CGFloat(width), CGFloat(height))
        return CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
    }
}
