import AppKit

/// How a click shows in a recording.
struct ClickStyle: Equatable {
    var color = ClickColor.accent
    /// How wide the ring grows, in points.
    var size: CGFloat = 44
    /// A solid disc; off, a ring with a faint fill.
    var isFilled = false
    /// It widens and fades; off, it stands and goes.
    var isAnimated = true

    static let sizes: ClosedRange<Double> = 24...96
    /// What the options offer; one set another way shows as the nearest.
    static let stops: [CGFloat] = [28, 44, 72]
    var stop: Int { Self.stops.indices.min { abs(Self.stops[$0] - size) < abs(Self.stops[$1] - size) } ?? 0 }
}

enum ClickColor: String, CaseIterable {
    case accent, blue, purple, pink, red, orange, yellow, green, gray

    var title: String {
        switch self {
        case .accent: String(localized: .settingsClickColorAccent)
        case .blue: String(localized: .settingsClickColorBlue)
        case .purple: String(localized: .settingsClickColorPurple)
        case .pink: String(localized: .settingsClickColorPink)
        case .red: String(localized: .settingsClickColorRed)
        case .orange: String(localized: .settingsClickColorOrange)
        case .yellow: String(localized: .settingsClickColorYellow)
        case .green: String(localized: .settingsClickColorGreen)
        case .gray: String(localized: .settingsClickColorGray)
        }
    }

    var color: NSColor {
        switch self {
        case .accent: .controlAccentColor
        case .blue: .systemBlue
        case .purple: .systemPurple
        case .pink: .systemPink
        case .red: .systemRed
        case .orange: .systemOrange
        case .yellow: .systemYellow
        case .green: .systemGreen
        case .gray: .systemGray
        }
    }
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
    var theme = KeystrokeTheme.dark
    /// What is behind the keys shows through, blurred; off, a plain plate.
    var blursBackground = true
}

/// The stops of the size slider; small, medium and large were the only ones
/// once and keep their names.
enum KeystrokeSize: String, CaseIterable {
    case tiny, smaller, small, medium, large, larger, huge

    /// Times the usual letters and room round them.
    var scale: CGFloat {
        switch self {
        case .tiny: 0.4
        case .smaller: 0.6
        case .small: 0.8
        case .medium: 1
        case .large: 1.2
        case .larger: 1.4
        case .huge: 1.6
        }
    }
}

enum KeystrokeTheme: String, CaseIterable {
    case dark, light

    var title: String {
        switch self {
        case .dark: String(localized: .settingsOptionThemeDark)
        case .light: String(localized: .settingsOptionThemeLight)
        }
    }

    var appearanceName: NSAppearance.Name { self == .dark ? .darkAqua : .aqua }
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
