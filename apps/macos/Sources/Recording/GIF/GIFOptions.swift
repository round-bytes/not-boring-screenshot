import CoreGraphics

/// How a GIF is made.
struct GIFOptions: Equatable {
    var fps = 15
    /// 0 is the smallest file, 1 the best picture.
    var quality = 0.7
    /// Writes only what changes from one frame to the next.
    var optimizes = true
    /// The most pixels it is wide; nil keeps the movie's own.
    var maxWidth: Int? = 800

    /// The most colours a frame has.
    var colors: Int { 64 + Int((min(max(quality, 0), 1) * 192).rounded()) }
    /// Mixes the colours a frame has for those it lacks.
    var dithers: Bool { quality > 0.5 }
    /// Never larger than the movie.
    func size(for movie: CGSize) -> CGSize {
        guard let maxWidth, movie.width > CGFloat(maxWidth) else { return movie }
        return CGSize(width: CGFloat(maxWidth), height: max((movie.height * CGFloat(maxWidth) / movie.width).rounded(), 1))
    }
}

/// How wide a GIF is at most.
enum GIFSize: String, CaseIterable {
    case original, w1200, w800, w640, w480

    /// nil keeps the recording's own width.
    var maxWidth: Int? {
        switch self {
        case .original: nil
        case .w1200: 1200
        case .w800: 800
        case .w640: 640
        case .w480: 480
        }
    }

    var title: String { maxWidth.map { "\($0) × auto" } ?? "Original" }
}
