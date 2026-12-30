import KeyboardShortcuts

// Defaults avoid the system's ⇧⌘3/4/5. Option+Shift shortcuts are allowed for
// this app: KeyboardShortcuts only restricts them for sandboxed apps on
// macOS 15.0 and 15.1, this app is not sandboxed, and RegisterEventHotKey
// accepts ⌥⇧4 on macOS 26.
extension KeyboardShortcuts.Name {
    /// Default ⌥⇧4.
    static let captureArea = Self("captureArea", initial: .init(.four, modifiers: [.option, .shift]))
    /// Default ⌥⇧5, which was Capture Window's (`AllInOneShortcut`).
    static let allInOne = Self("allInOne", initial: .init(.five, modifiers: [.option, .shift]))
    /// No default.
    static let captureWindow = Self("captureWindow")
    /// Default ⌥⇧3.
    static let captureFullscreen = Self("captureFullscreen", initial: .init(.three, modifiers: [.option, .shift]))

    /// No default.
    static let capturePreviousArea = Self("capturePreviousArea")

    // The rest have no default.
    static let selfTimer = Self("selfTimer")
    static let toggleDesktopIcons = Self("toggleDesktopIcons")
    static let openCaptureHistory = Self("openCaptureHistory")
    static let restoreLastCapture = Self("restoreLastCapture")
    static let captureAreaCopy = Self("captureAreaCopy")
    static let captureAreaSave = Self("captureAreaSave")
    static let captureAreaUpload = Self("captureAreaUpload")
    static let captureAreaAnnotate = Self("captureAreaAnnotate")
    static let captureAreaPin = Self("captureAreaPin")
    static let scrollingCapture = Self("scrollingCapture")
    static let captureText = Self("captureText")
    static let captureTextWithLineBreaks = Self("captureTextWithLineBreaks")
    static let captureTextWithoutLineBreaks = Self("captureTextWithoutLineBreaks")
    static let recordScreen = Self("recordScreen")
    static let pauseResumeRecording = Self("pauseResumeRecording")
    static let restartRecording = Self("restartRecording")
    static let toggleCameraFullscreen = Self("toggleCameraFullscreen")
    static let toggleOverlays = Self("toggleOverlays")
    static let saveAllOverlays = Self("saveAllOverlays")
    static let closeAllOverlays = Self("closeAllOverlays")
    static let pinImageFromFile = Self("pinImageFromFile")
    static let togglePins = Self("togglePins")
    static let closeAllPins = Self("closeAllPins")
    static let pinLastScreenshot = Self("pinLastScreenshot")
    static let annotateOpenFile = Self("annotateOpenFile")
    static let annotateFromClipboard = Self("annotateFromClipboard")
    static let annotateLastScreenshot = Self("annotateLastScreenshot")

    /// Shortcuts that take a capture. Each also works with Control added,
    /// copying to the clipboard only (`ControlCopyShortcuts`).
    static let captureNames: [Self] = [
        .allInOne, .captureArea, .capturePreviousArea, .captureWindow, .captureFullscreen, .selfTimer,
        .captureAreaCopy, .captureAreaSave, .captureAreaUpload, .captureAreaAnnotate, .captureAreaPin,
    ]

    /// Every global shortcut, in the Shortcuts tab's order.
    static let allNames: [Self] = ShortcutCatalogue.groups(isCloudAvailable: true).flatMap(\.rows).compactMap(\.globalName)

    /// The after-capture action a "Capture Area & …" shortcut runs.
    var areaAction: AfterCaptureAction? {
        switch self {
        case .captureAreaCopy: return .copy
        case .captureAreaSave: return .save
        case .captureAreaUpload: return .upload
        case .captureAreaAnnotate: return .annotate
        case .captureAreaPin: return .pin
        default: return nil
        }
    }
}

/// One line of the Shortcuts tab.
enum ShortcutRow: Equatable {
    case global(KeyboardShortcuts.Name, String)
    case editor(EditorCommand)
    case recording(RecordingCommand)
    case scrolling(ScrollingCommand)

    var title: String {
        switch self {
        case .global(_, let title): return title
        case .editor(let command): return command.title
        case .recording(let command): return command.title
        case .scrolling(let command): return command.title
        }
    }

    var globalName: KeyboardShortcuts.Name? {
        if case .global(let name, _) = self { return name }
        return nil
    }
}

struct ShortcutGroup: Equatable {
    let emoji: String
    let title: String
    let rows: [ShortcutRow]
}

/// The Shortcuts tab's groups and rows, in the order shown. Actions
/// for features the app does not have are left out.
enum ShortcutCatalogue {
    static var groups: [ShortcutGroup] { groups(isCloudAvailable: false) }

    static func groups(isCloudAvailable cloud: Bool) -> [ShortcutGroup] {
        func editor(_ commands: [EditorCommand]) -> [ShortcutRow] {
            commands.filter { $0.isAvailable(isCloudAvailable: cloud) }.map(ShortcutRow.editor)
        }
        var screenshots: [ShortcutRow] = [
            .global(.captureArea, String(localized: .menuCaptureArea)),
            .global(.capturePreviousArea, String(localized: .menuCapturePreviousArea)),
            .global(.captureFullscreen, String(localized: .menuCaptureFullscreen)),
            .global(.captureWindow, String(localized: .menuCaptureWindow)),
            .global(.selfTimer, String(localized: .menuSelfTimer)),
            .global(.captureAreaCopy, String(localized: .shortcutListAreaCopy)),
            .global(.captureAreaSave, String(localized: .shortcutListAreaSave)),
        ]
        if cloud { screenshots.append(.global(.captureAreaUpload, String(localized: .shortcutListAreaUpload))) }
        screenshots += [
            .global(.captureAreaAnnotate, String(localized: .shortcutListAreaAnnotate)),
            .global(.captureAreaPin, String(localized: .shortcutListAreaPin)),
        ]
        return [
            ShortcutGroup(emoji: "⚙️", title: String(localized: .settingsRecordingGeneral), rows: [
                .global(.allInOne, String(localized: .menuAllInOne)), .global(.toggleDesktopIcons, String(localized: .shortcutListToggleDesktopIcons)),
                .global(.openCaptureHistory, String(localized: .shortcutListOpenHistory)), .global(.restoreLastCapture, String(localized: .shortcutListRestoreLast)),
            ]),
            ShortcutGroup(emoji: "📸", title: String(localized: .settingsTabScreenshots), rows: screenshots),
            ShortcutGroup(emoji: "🎥", title: String(localized: .shortcutListScreenRecording), rows: [
                .global(.recordScreen, String(localized: .shortcutListRecordOrStop)),
                .recording(.selectWindow), .recording(.startVideo), .recording(.startGIF),
                .global(.pauseResumeRecording, String(localized: .shortcutListPauseResume)),
                .global(.restartRecording, String(localized: .shortcutListRestartRecording)),
                .global(.toggleCameraFullscreen, String(localized: .shortcutListCameraFullscreen)),
            ]),
            ShortcutGroup(emoji: "🖱️", title: String(localized: .shortcutListScrollingCapture), rows: [.global(.scrollingCapture, String(localized: .shortcutListScrollingCapture)), .scrolling(.startStop)]),
            ShortcutGroup(emoji: "🔤", title: "OCR", rows: [
                .global(.captureText, String(localized: .shortcutListCaptureText)),
                .global(.captureTextWithLineBreaks, String(localized: .shortcutListCaptureTextWithBreaks)),
                .global(.captureTextWithoutLineBreaks, String(localized: .shortcutListCaptureTextWithoutBreaks)),
            ]),
            ShortcutGroup(emoji: "🖼️", title: String(localized: .shortcutListQuickAccess), rows: [
                .global(.toggleOverlays, String(localized: .shortcutListToggleOverlays)),
                .global(.saveAllOverlays, String(localized: .shortcutListSaveAllOverlays)),
                .global(.closeAllOverlays, String(localized: .shortcutListCloseAllOverlays)),
            ]),
            ShortcutGroup(emoji: "📌", title: String(localized: .commonPin), rows: [
                .global(.pinImageFromFile, String(localized: .shortcutListPinFile)),
                .global(.togglePins, String(localized: .shortcutListTogglePins)),
                .global(.closeAllPins, String(localized: .shortcutListCloseAllPins)),
                .global(.pinLastScreenshot, String(localized: .shortcutListPinLast)),
            ]),
            ShortcutGroup(emoji: "📝", title: String(localized: .editorAnnotate), rows: [
                .global(.annotateOpenFile, String(localized: .shortcutListOpenFile)),
                .global(.annotateFromClipboard, String(localized: .shortcutListOpenClipboard)),
                .global(.annotateLastScreenshot, String(localized: .shortcutListAnnotateLast)),
            ] + editor([.copyObject, .duplicateObject, .save, .saveAs, .copyScreenshot, .upload, .print, .pin, .addScreenshot, .addScreenshotFile])),
            ShortcutGroup(emoji: "✏️", title: String(localized: .shortcutListAnnotateTools), rows: editor([
                .increaseToolSize, .decreaseToolSize, .backgroundTool, .toolMove, .toolCrop, .toolDraw, .toolHighlighter, .toolLine,
                .toolText, .toolArrow, .toolCounter, .toolEllipse, .toolRedaction, .toolSpotlight, .toolRectangle, .toolFilledRectangle,
            ])),
        ]
    }
}

/// Reads and writes the app's global shortcuts. A protocol so the welcome
/// guide can be tested without changing the real ones.
@MainActor
protocol ShortcutStoring: AnyObject {
    func shortcut(for name: KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut?
    func setShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name)
}

/// The real store: KeyboardShortcuts' own.
final class KeyboardShortcutsStore: ShortcutStoring {
    func shortcut(for name: KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? {
        KeyboardShortcuts.getShortcut(for: name)
    }

    func setShortcut(_ shortcut: KeyboardShortcuts.Shortcut?, for name: KeyboardShortcuts.Name) {
        KeyboardShortcuts.setShortcut(shortcut, for: name)
    }
}
