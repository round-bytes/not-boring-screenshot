import CoreGraphics

/// How a written movie differs from the recording besides what is kept of it.
struct ExportOptions: Equatable {
    enum Quality: String, CaseIterable {
        case high, medium, low

        /// Of the recording's own bit rate.
        var rate: Double {
            switch self {
            case .high: 1
            case .medium: 0.5
            case .low: 0.2
            }
        }

        var title: String {
            switch self {
            case .high: String(localized: .videoQualityHigh)
            case .medium: String(localized: .videoQualityMedium)
            case .low: String(localized: .videoQualityLow)
            }
        }
    }

    static let heights = [1080, 720, 480]

    var quality = Quality.high
    /// The most pixels high; nil keeps the size.
    var maxHeight: Int?
    /// 0 to 1 of the recorded volume.
    var volume = 1.0
    var isMono = false
    /// The sounds become one track even when nothing else about them changes.
    var mergesSound = false

    var changesPictures: Bool { quality != .high || maxHeight != nil }
    var changesSound: Bool { volume != 1 || isMono || mergesSound }

    /// The size written for pictures of `source`; sides are even.
    func size(for source: CGSize) -> CGSize {
        guard let maxHeight, source.height > CGFloat(maxHeight) else { return source }
        let scale = CGFloat(maxHeight) / source.height
        return CGSize(width: (source.width * scale / 2).rounded() * 2, height: CGFloat(maxHeight))
    }
}
