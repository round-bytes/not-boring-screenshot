import Foundation

/// One command of the URL scheme, as
/// `notboringscreenshot://capture-area?x=0&y=0&width=200&height=100&action=copy`.
///
/// The names and parameters follow the reference's scheme. There is no
/// `upload` action: a link on a web page must not be able to publish what is
/// on the screen.
enum URLCommand: Equatable {
    static let scheme = "notboringscreenshot"

    /// Where on a display, in points from its lower left corner. `display` 1
    /// is the main one; nil is the one under the pointer.
    struct Place: Equatable {
        var rect: CGRect?
        var display: Int?
    }

    enum Action: String { case copy, save, annotate, pin }

    case allInOne(Place)
    case captureArea(Place, Action?)
    case capturePreviousArea(Action?)
    case captureFullscreen(Place, Action?)
    case captureWindow(Action?)
    case selfTimer(Place, Action?)
    case scrollingCapture(Place)
    case recordScreen(Place)
    case captureText(path: String?, Place, lineBreaks: Bool?)
    case pin(path: String?)
    case openAnnotate(path: String?)
    case openFromClipboard
    case addOverlay(path: String)
    case toggleDesktopIcons, hideDesktopIcons, showDesktopIcons
    case openHistory, restoreRecentlyClosed
    case openSettings(SettingsTab?)

    /// nil for another scheme, an unknown command, or a parameter that does
    /// not mean anything: a half-understood command is not run.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let name = parts.host?.lowercased() else { return nil }
        var values: [String: String] = [:]
        for item in parts.queryItems ?? [] { values[item.name.lowercased()] = item.value ?? "" }

        var isBad = false
        func number(_ key: String) -> CGFloat? {
            guard let text = values[key] else { return nil }
            guard let value = Double(text), value.isFinite, abs(value) <= 100_000 else { isBad = true; return nil }
            return CGFloat(value)
        }
        func flag(_ key: String) -> Bool? {
            guard let text = values[key]?.lowercased() else { return nil }
            guard let value = Bool(text) else { isBad = true; return nil }
            return value
        }
        let x = number("x"), y = number("y"), width = number("width"), height = number("height")
        var place = Place()
        if let x, let y, let width, let height, width >= 1, height >= 1 {
            place.rect = CGRect(x: x, y: y, width: width, height: height)
        } else if x != nil || y != nil || width != nil || height != nil {
            isBad = true
        }
        if let text = values["display"] {
            if let display = Int(text), display >= 1 { place.display = display } else { isBad = true }
        }
        var action: Action?
        if let text = values["action"] {
            action = Action(rawValue: text.lowercased())
            if action == nil { isBad = true }
        }
        let lineBreaks = flag("linebreaks")
        var path: String?
        if let text = values["filepath"] {
            if text.hasPrefix("/") { path = text } else { isBad = true }
        }

        let command: URLCommand
        switch name {
        case "all-in-one": command = .allInOne(place)
        case "capture-area": command = .captureArea(place, action)
        case "capture-previous-area": command = .capturePreviousArea(action)
        case "capture-fullscreen": command = .captureFullscreen(place, action)
        case "capture-window": command = .captureWindow(action)
        case "self-timer": command = .selfTimer(place, action)
        case "scrolling-capture": command = .scrollingCapture(place)
        case "record-screen": command = .recordScreen(place)
        case "capture-text": command = .captureText(path: path, place, lineBreaks: lineBreaks)
        case "pin": command = .pin(path: path)
        case "open-annotate": command = .openAnnotate(path: path)
        case "open-from-clipboard": command = .openFromClipboard
        case "add-quick-access-overlay":
            guard let path else { return nil }
            command = .addOverlay(path: path)
        case "toggle-desktop-icons": command = .toggleDesktopIcons
        case "hide-desktop-icons": command = .hideDesktopIcons
        case "show-desktop-icons": command = .showDesktopIcons
        case "open-history": command = .openHistory
        case "restore-recently-closed": command = .restoreRecentlyClosed
        case "open-settings":
            var tab: SettingsTab?
            if let text = values["tab"]?.lowercased() {
                tab = SettingsTab.allCases.first { $0.rawValue.lowercased() == text }
                if tab == nil { isBad = true }
            }
            command = .openSettings(tab)
        default: return nil
        }
        guard !isBad else { return nil }
        self = command
    }
}
