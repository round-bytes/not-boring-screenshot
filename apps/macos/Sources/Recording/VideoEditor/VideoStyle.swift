import Foundation

/// How a recording is dressed up when it is written from the Trim window.
struct VideoStyle: Equatable {
    enum Backdrop: String, CaseIterable {
        case none, white, graphite, ocean, sunset, violet

        /// From the upper left to the lower right, as red, green, blue.
        var colors: (from: (Double, Double, Double), to: (Double, Double, Double)) {
            switch self {
            case .none: ((0, 0, 0), (0, 0, 0))
            case .white: ((0.97, 0.97, 0.98), (0.91, 0.91, 0.93))
            case .graphite: ((0.26, 0.27, 0.30), (0.10, 0.10, 0.12))
            case .ocean: ((0.13, 0.62, 0.90), (0.18, 0.22, 0.62))
            case .sunset: ((0.98, 0.60, 0.28), (0.82, 0.20, 0.46))
            case .violet: ((0.55, 0.36, 0.94), (0.20, 0.10, 0.45))
            }
        }

        var title: String {
            switch self {
            case .none: String(localized: .videoBackdropNone)
            case .white: String(localized: .videoBackdropWhite)
            case .graphite: String(localized: .videoBackdropGraphite)
            case .ocean: String(localized: .videoBackdropOcean)
            case .sunset: String(localized: .videoBackdropSunset)
            case .violet: String(localized: .videoBackdropViolet)
            }
        }
    }

    enum Shape: String, CaseIterable {
        case original, landscape, square, vertical

        /// Width over height; nil keeps the recording's own.
        var ratio: CGFloat? {
            switch self {
            case .original: nil
            case .landscape: 16.0 / 9
            case .square: 1
            case .vertical: 9.0 / 16
            }
        }

        var title: String {
            switch self {
            case .original: String(localized: .videoShapeOriginal)
            case .landscape: String(localized: .videoShapeLandscape)
            case .square: String(localized: .videoShapeSquare)
            case .vertical: String(localized: .videoShapeVertical)
            }
        }
    }

    var backdrop = Backdrop.none
    var shape = Shape.original
    /// Round the picture, as a share of the canvas's shorter side. Only on a
    /// backdrop.
    var padding = 0.06
    var roundsCorners = true
    var castsShadow = true
    var zoomsOnClicks = false
    /// Placed by hand, with those made from clicks among them; nil while
    /// nobody changed what `zoomsOnClicks` makes.
    var zooms: [ZoomPart]?
    var zoom = 2.0
    /// 0 for none, up to 1.
    var motionBlur = 0.0
    var showsClicks = false
    /// The view goes where the pointer goes while zoomed in on clicks.
    var followsPointer = true
    /// Only for a recording made without the pointer.
    var drawsPointer = false
    var pointerSize = 1.0
    /// 0 for the pointer as it moved, up to 1 for evened out.
    var pointerSmoothing = 0.5

    func zooms(for track: ClickTrack, duration: TimeInterval? = nil) -> [ZoomPart] {
        zooms ?? (zoomsOnClicks ? .fromClicks(track.clicks, duration: duration) : [])
    }

    private var hasZooms: Bool { zooms.map { !$0.isEmpty } ?? zoomsOnClicks }

    static let paddings = 0.0...0.2, zooms = 1.3...3.0, pointerSizes = 1.0...3.0

    /// What a recording made without the pointer is written as at first.
    static var pointerOnly: VideoStyle {
        var style = VideoStyle()
        style.drawsPointer = true
        return style
    }

    /// Nothing but the pointer is added, so it can be drawn again later.
    var keepsTheTake: Bool { backdrop == .none && shape == .original && !hasZooms && !showsClicks }

    /// Nothing to draw: the recording is written as it is.
    var isPlain: Bool { keepsTheTake && !drawsPointer }

    /// No side longer than this.
    private static let longest: CGFloat = 3840

    /// The size of the picture written for a recording of `source` pixels.
    func canvas(for source: CGSize) -> CGSize {
        var size = source
        if let ratio = shape.ratio {
            let long = max(source.width, source.height)
            size = ratio >= 1 ? CGSize(width: long, height: long / ratio) : CGSize(width: long * ratio, height: long)
        }
        let fit = min(1, Self.longest / max(size.width, size.height))
        // H.264 takes only even sizes.
        func even(_ value: CGFloat) -> CGFloat { max((value * fit / 2).rounded(.down) * 2, 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// Where the recording goes on that canvas.
    func frame(of source: CGSize, on canvas: CGSize) -> CGRect {
        let inset = backdrop == .none ? 0 : (min(canvas.width, canvas.height) * padding).rounded()
        let room = CGRect(origin: .zero, size: canvas).insetBy(dx: inset, dy: inset)
        let scale = min(room.width / source.width, room.height / source.height)
        let size = CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
        return CGRect(x: (room.midX - size.width / 2).rounded(), y: (room.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }
}
