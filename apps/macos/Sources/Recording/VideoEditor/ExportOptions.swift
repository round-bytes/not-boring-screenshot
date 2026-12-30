import CoreGraphics

/// How a written movie differs from the recording besides what is kept of it.
struct ExportOptions: Equatable {
    /// In the slider's order, left to right.
    enum Quality: String, CaseIterable {
        case minimum, veryLow, low, medium, high, veryHigh, maximum

        /// Of the recording's own bit rate.
        var rate: Double {
            switch self {
            case .minimum: 0.1
            case .veryLow: 0.2
            case .low: 0.35
            case .medium: 0.5
            case .high: 0.7
            case .veryHigh: 0.85
            case .maximum: 1
            }
        }

        /// About how large the pictures of a screen get, of the recording's
        /// own: a still screen never uses up its bit rate.
        var share: Double {
            switch self {
            case .minimum: 0.35
            case .veryLow: 0.5
            case .low: 0.67
            case .medium: 0.8
            case .high: 0.9
            case .veryHigh: 0.95
            case .maximum: 1
            }
        }

        var title: String {
            switch self {
            case .minimum: String(localized: .videoQualityMinimum)
            case .veryLow: String(localized: .videoQualityVeryLow)
            case .low: String(localized: .videoQualityLow)
            case .medium: String(localized: .videoQualityMedium)
            case .high: String(localized: .videoQualityHigh)
            case .veryHigh: String(localized: .videoQualityVeryHigh)
            case .maximum: String(localized: .videoQualityMaximum)
            }
        }
    }

    /// How large the pictures are written. The shape stays, so one side says
    /// it all, and they are never made larger.
    enum Fit: Hashable {
        case original
        case width(Int)
        case height(Int)
    }

    static let heights = [1080, 720, 480]
    /// How loud it can be made, of the recorded volume.
    static let volumes = 0.0...2.0
    /// No side is written smaller: encoders refuse very small pictures.
    static let shortest = 64

    /// The recording as it is, until something else is chosen.
    var quality = Quality.maximum
    var fit = Fit.original
    /// Of the recorded volume, within `volumes`.
    var volume = 1.0
    var isMono = false
    /// The sounds become one track even when nothing else about them changes.
    var mergesSound = false

    /// Bits a second of the sounds written as one.
    var soundRate: Int { isMono ? 96_000 : 160_000 }

    var changesPictures: Bool { quality != .maximum || fit != .original }
    var changesSound: Bool { volume != 1 || isMono || mergesSound }

    /// The size written for pictures of `source`; sides are even, as H.264
    /// needs them.
    func size(for source: CGSize) -> CGSize {
        let wanted: CGFloat = switch fit {
        case .original: 1
        case .width(let width): CGFloat(width) / max(source.width, 1)
        case .height(let height): CGFloat(height) / max(source.height, 1)
        }
        guard wanted < 1 else { return source }
        let scale = min(max(wanted, CGFloat(Self.shortest) / max(min(source.width, source.height), 1)), 1)
        func even(_ side: CGFloat) -> CGFloat { (side * scale / 2).rounded() * 2 }
        return CGSize(width: even(source.width), height: even(source.height))
    }
}
