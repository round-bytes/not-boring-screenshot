import AppKit

/// How a click shows in a recording.
struct ClickStyle: Equatable {
    /// "#RRGGBB"; see `HexColor`.
    var colorHex = "#FFCC00"
    /// How wide the ring grows, in points.
    var size: CGFloat = 44
    /// A solid disc; off, a ring with a faint fill.
    var isFilled = false
    /// It widens and fades; off, it stands and goes.
    var isAnimated = true

    static let sizes: ClosedRange<Double> = 24...96
}

enum KeystrokePosition: String, CaseIterable {
    case topLeft, topCenter, topRight, bottomLeft, bottomCenter, bottomRight

    var isAtTop: Bool { self == .topLeft || self == .topCenter || self == .topRight }

    var title: String {
        switch self {
        case .topLeft: String(localized: .settingsOptionTopLeft)
        case .topCenter: String(localized: .settingsOptionTopCenter)
        case .topRight: String(localized: .settingsOptionTopRight)
        case .bottomLeft: String(localized: .settingsOptionBottomLeft)
        case .bottomCenter: String(localized: .settingsOptionBottomCenter)
        case .bottomRight: String(localized: .settingsOptionBottomRight)
        }
    }
}

/// Which keys show in a recording, and where.
struct KeystrokeStyle: Equatable {
    /// Only what is pressed together with ⌘, ⌃ or ⌥: what is typed, and with
    /// it a password, stays out of the picture.
    var onlyShortcuts = true
    var position = KeystrokePosition.bottomCenter
    var size = KeystrokeSize.medium
    var theme = KeystrokeTheme.automatic
    /// What is behind the keys shows through, blurred; off, a plain plate.
    var blursBackground = true
}

enum KeystrokeSize: String, CaseIterable {
    case small, medium, large

    /// Times the usual letters and room round them.
    var scale: CGFloat {
        switch self {
        case .small: 0.7
        case .medium: 1
        case .large: 1.4
        }
    }

    var title: String {
        switch self {
        case .small: String(localized: .commonSmall)
        case .medium: String(localized: .commonMedium)
        case .large: String(localized: .commonLarge)
        }
    }
}

enum KeystrokeTheme: String, CaseIterable {
    case automatic, dark, light

    var title: String {
        switch self {
        case .automatic: String(localized: .settingsOptionThemeAutomatic)
        case .dark: String(localized: .settingsOptionThemeDark)
        case .light: String(localized: .settingsOptionThemeLight)
        }
    }

    /// nil is the system's own.
    var appearanceName: NSAppearance.Name? {
        switch self {
        case .automatic: nil
        case .dark: .darkAqua
        case .light: .aqua
        }
    }
}

enum CameraShape: String, CaseIterable {
    case circle, square, wide

    /// The picture's size when `side` is its height.
    func size(height: CGFloat) -> CGSize {
        CGSize(width: self == .wide ? (height * 16 / 9).rounded() : height, height: height)
    }

    func cornerRadius(of size: CGSize) -> CGFloat {
        self == .circle ? size.height / 2 : (size.height / 10).rounded()
    }

    var title: String {
        switch self {
        case .circle: String(localized: .recordingShapeCircle)
        case .square: String(localized: .recordingShapeSquare)
        case .wide: String(localized: .recordingShapeWide)
        }
    }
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
        case .small: String(localized: .commonSmall)
        case .medium: String(localized: .commonMedium)
        case .large: String(localized: .commonLarge)
        }
    }
}
