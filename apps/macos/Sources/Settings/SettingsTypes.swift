import Foundation

/// Which side of the display the quick-access thumbnails stack on.
enum OverlaySide: String, CaseIterable {
    case left, right

    var title: String {
        switch self {
        case .left: return String(localized: .settingsOptionBottomLeft)
        case .right: return String(localized: .settingsOptionBottomRight)
        }
    }
}

/// The sound played when a capture is taken. `.standard` is macOS's own
/// screen-capture sound; the others are the system alert sounds of the same
/// names. None is copied into the app.
enum ShutterSound: String, CaseIterable {
    case standard, basso, blow, bottle, frog, funk, glass, hero, morse, ping, pop, purr, sosumi, submarine, tink

    var title: String {
        switch self {
        case .standard: return String(localized: .commonDefaultValue)
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

/// What sits behind a window capture.
enum WindowBackground: String, CaseIterable {
    case wallpaper, transparent

    var title: String {
        switch self {
        case .wallpaper: return String(localized: .settingsOptionWithWallpaper)
        case .transparent: return String(localized: .settingsOptionTransparent)
        }
    }
}

/// What a quick-access thumbnail does when its auto-close time is up.
enum AutoCloseAction: String, CaseIterable {
    case saveAndClose, close

    var title: String {
        switch self {
        case .saveAndClose: return String(localized: .settingsOptionSaveAndClose)
        case .close: return String(localized: .commonClose)
        }
    }
}

/// How long a quick-access thumbnail stays before closing itself.
enum AutoCloseInterval: String, CaseIterable {
    case s10, s30, m1, m5, m10

    var seconds: TimeInterval {
        switch self {
        case .s10: return 10
        case .s30: return 30
        case .m1: return 60
        case .m5: return 300
        case .m10: return 600
        }
    }

    var title: String {
        switch self {
        case .s10: return String(localized: .settingsOptionTenSeconds)
        case .s30: return String(localized: .settingsOptionThirtySeconds)
        case .m1: return String(localized: .settingsOptionOneMinute)
        case .m5: return String(localized: .settingsOptionFiveMinutes)
        case .m10: return String(localized: .settingsOptionTenMinutes)
        }
    }
}

/// How long Self-Timer counts down.
enum SelfTimerInterval: String, CaseIterable {
    case s3, s5, s10

    var seconds: Int {
        switch self {
        case .s3: return 3
        case .s5: return 5
        case .s10: return 10
        }
    }

    var title: String { String(localized: .settingsOptionSeconds(count: seconds)) }
}

/// What a thumbnail's Save button does (Option-click does the other).
enum SaveButtonBehavior: String, CaseIterable {
    case exportLocation, askEveryTime

    var title: String {
        switch self {
        case .exportLocation: return String(localized: .settingsOptionSaveToExport)
        case .askEveryTime: return String(localized: .settingsOptionAskEveryTime)
        }
    }
}

/// Full-length guide lines through the pointer while choosing an area.
enum CrosshairMode: String, CaseIterable {
    case enabled, command, disabled

    var title: String {
        switch self {
        case .command: return String(localized: .settingsOptionWhenCommandHeld)
        case .disabled: return String(localized: .settingsOptionDisabled)
        case .enabled: return String(localized: .settingsOptionEnabled)
        }
    }
}

/// The most a video is high.
enum VideoResolution: String, CaseIterable {
    case original, p2160, p1440, p1080, p720, p480

    /// In pixels; nil keeps the recorded screen's own.
    var maxHeight: Int? { Int(rawValue.dropFirst()) }
    var title: String { maxHeight.map { "\($0)p" } ?? String(localized: .settingsOptionOriginal) }
}

enum VideoFPS: String, CaseIterable {
    case f60, f50, f48, f30, f25, f24, f15, f10

    var framesPerSecond: Int { Int(rawValue.dropFirst()) ?? 60 }
    var title: String { "\(framesPerSecond)" }
}

/// What Copy puts on the clipboard.
enum ClipboardMode: String, CaseIterable {
    case fileAndImage, imageOnly, fileOnly

    var title: String {
        switch self {
        case .fileAndImage: return String(localized: .settingsOptionFileAndImage)
        case .imageOnly: return String(localized: .settingsOptionImageOnly)
        case .fileOnly: return String(localized: .settingsOptionFileOnly)
        }
    }

    var includesImage: Bool { self != .fileOnly }
    var includesFile: Bool { self != .imageOnly }
}

/// How long a new Not Boring Cloud link works.
enum LinkExpiry: String, CaseIterable {
    case never, day, week, month

    var seconds: UInt64? {
        switch self {
        case .never: nil
        case .day: 24 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        case .month: 30 * 24 * 60 * 60
        }
    }

    var title: String {
        switch self {
        case .never: String(localized: .settingsCloudExpiryNever)
        case .day: String(localized: .settingsCloudExpiryDay)
        case .week: String(localized: .settingsCloudExpiryWeek)
        case .month: String(localized: .settingsCloudExpiryMonth)
        }
    }
}
