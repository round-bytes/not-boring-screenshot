import CoreGraphics

/// How a click shows in a recording.
struct ClickStyle: Equatable {
    /// "#RRGGBB"; see `HexColor`.
    var colorHex = "#FFCC00"
    /// How wide the ring grows, in points.
    var size: CGFloat = 44

    static let sizes: ClosedRange<Double> = 24...96
}

enum KeystrokePosition: String, CaseIterable {
    case bottomLeft, bottomCenter, bottomRight

    var title: String {
        switch self {
        case .bottomLeft: "Bottom left"
        case .bottomCenter: "Bottom center"
        case .bottomRight: "Bottom right"
        }
    }
}

/// Which keys show in a recording, and where.
struct KeystrokeStyle: Equatable {
    /// Only what is pressed together with ⌘, ⌃ or ⌥: what is typed, and with
    /// it a password, stays out of the picture.
    var onlyShortcuts = true
    var position = KeystrokePosition.bottomCenter
}

enum CameraSize: String, CaseIterable {
    case small, medium, large

    /// How wide the round picture is, in points.
    var side: CGFloat {
        switch self {
        case .small: 120
        case .medium: 180
        case .large: 260
        }
    }

    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }
}
