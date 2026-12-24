import Foundation

/// Which side of the display the quick-access thumbnails stack on.
enum OverlaySide: String, CaseIterable {
    case left, right

    var title: String {
        switch self {
        case .left: return "Bottom left"
        case .right: return "Bottom right"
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
        case .standard: return "Default"
        default: return rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        }
    }
}

/// What sits behind a window capture.
enum WindowBackground: String, CaseIterable {
    case wallpaper, transparent

    var title: String {
        switch self {
        case .wallpaper: return "With wallpaper"
        case .transparent: return "Transparent"
        }
    }
}

/// What a quick-access thumbnail does when its auto-close time is up.
enum AutoCloseAction: String, CaseIterable {
    case saveAndClose, close

    var title: String {
        switch self {
        case .saveAndClose: return "Save and Close"
        case .close: return "Close"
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
        case .s10: return "10 seconds"
        case .s30: return "30 seconds"
        case .m1: return "1 minute"
        case .m5: return "5 minutes"
        case .m10: return "10 minutes"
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

    var title: String { "\(seconds) seconds" }
}

/// What a thumbnail's Save button does (Option-click does the other).
enum SaveButtonBehavior: String, CaseIterable {
    case exportLocation, askEveryTime

    var title: String {
        switch self {
        case .exportLocation: return "Save to “Export location”"
        case .askEveryTime: return "Ask every time"
        }
    }
}

/// Full-length guide lines through the pointer while choosing an area.
enum CrosshairMode: String, CaseIterable {
    case disabled, enabled

    var title: String {
        switch self {
        case .disabled: return "Disabled"
        case .enabled: return "Enabled"
        }
    }
}

/// The most a video is high.
enum VideoResolution: String, CaseIterable {
    case original, p2160, p1440, p1080, p720

    /// In pixels; nil keeps the recorded screen's own.
    var maxHeight: Int? { Int(rawValue.dropFirst()) }
    var title: String { maxHeight.map { "\($0)p" } ?? "Original" }
}

enum VideoFPS: String, CaseIterable {
    case f60, f30, f24

    var framesPerSecond: Int {
        switch self {
        case .f60: return 60
        case .f30: return 30
        case .f24: return 24
        }
    }

    var title: String { "\(framesPerSecond)" }
}

/// What Copy puts on the clipboard.
enum ClipboardMode: String, CaseIterable {
    case fileAndImage, imageOnly, fileOnly

    var title: String {
        switch self {
        case .fileAndImage: return "File & Image"
        case .imageOnly: return "Image only"
        case .fileOnly: return "File only"
        }
    }

    var includesImage: Bool { self != .fileOnly }
    var includesFile: Bool { self != .imageOnly }
}
