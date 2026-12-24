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
