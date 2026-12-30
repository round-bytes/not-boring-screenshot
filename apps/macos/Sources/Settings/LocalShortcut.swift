import AppKit
import Combine

/// A key combination that works only in one place (the editor, the start of
/// a recording). Unlike a global shortcut it may be a bare key ("K", "=").
struct LocalShortcut: Codable, Equatable, Hashable {
    /// The character the key types, lower-cased (Shift is in `modifiers`).
    var key: String
    var modifiers: NSEvent.ModifierFlags

    /// What the keypad's Enter types.
    static let enter = "\u{3}"
    /// The modifiers a shortcut can hold.
    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(key: String, modifiers: NSEvent.ModifierFlags = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers.intersection(Self.relevantModifiers)
    }

    /// The shortcut an event types, if it is a character key.
    init?(event: NSEvent) {
        guard event.type == .keyDown, let characters = event.charactersIgnoringModifiers, !characters.isEmpty else { return nil }
        // The keypad's Enter is a Return.
        self.init(key: characters == Self.enter ? "\r" : characters, modifiers: event.modifierFlags)
    }

    func matches(_ event: NSEvent) -> Bool {
        LocalShortcut(event: event) == self
    }

    /// True when the shortcut has no Command, Option or Control: it would be
    /// typed as text, so it never fires while text is being edited.
    var isTypable: Bool { modifiers.isDisjoint(with: [.command, .option, .control]) }

    /// "⇧⌘S", "K", "=".
    var displayString: String { modifiers.symbols + Self.keyName(key) }

    private static func keyName(_ key: String) -> String {
        switch key {
        case " ": return String(localized: .keySpace)
        case "\r": return "↩"
        case "\t": return "⇥"
        default: return key.uppercased()
        }
    }

    /// For a menu item: the key and its modifier mask.
    var keyEquivalent: (key: String, modifiers: NSEvent.ModifierFlags) { (key, modifiers) }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey { case key, modifiers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(key: try c.decode(String.self, forKey: .key),
                  modifiers: NSEvent.ModifierFlags(rawValue: try c.decode(UInt.self, forKey: .modifiers)))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key, forKey: .key)
        try c.encode(modifiers.rawValue, forKey: .modifiers)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(key)
        hasher.combine(modifiers.rawValue)
    }
}

extension NSEvent.ModifierFlags {
    /// "⌃⌥⇧⌘", in the order menus use.
    var symbols: String {
        [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { contains($0.0) }.map(\.1).joined()
    }
}

/// Something a key does in one place of the app. The commands of two places
/// may share a key.
protocol LocalCommand: RawRepresentable, CaseIterable, Hashable where RawValue == String {
    /// Where the user's changes are stored.
    static var defaultsKey: String { get }
    /// Whether Space and Return may be used without a modifier.
    static var takesSpaceAndReturn: Bool { get }
    var title: String { get }
    /// The factory shortcut (Settings → Shortcuts → Restore Defaults).
    var defaultShortcut: LocalShortcut? { get }
    /// False for a feature this build does not have.
    func isAvailable(isCloudAvailable: Bool) -> Bool
}

extension LocalCommand {
    static var takesSpaceAndReturn: Bool { false }
    func isAvailable(isCloudAvailable: Bool) -> Bool { true }

    static func available(isCloudAvailable: Bool) -> [Self] {
        allCases.filter { $0.isAvailable(isCloudAvailable: isCloudAvailable) }
    }
}

/// What a key does while the area to record is being chosen.
enum RecordingCommand: String, LocalCommand {
    case selectWindow, startVideo, startGIF

    static let defaultsKey = "recordingShortcuts"
    static let takesSpaceAndReturn = true

    var title: String {
        switch self {
        case .selectWindow: return String(localized: .commandSelectWindow)
        case .startVideo: return String(localized: .commandStartVideo)
        case .startGIF: return String(localized: .commandStartGif)
        }
    }

    var defaultShortcut: LocalShortcut? {
        switch self {
        case .selectWindow: return LocalShortcut(key: " ")
        case .startVideo: return LocalShortcut(key: "\r")
        case .startGIF: return LocalShortcut(key: "\r", modifiers: [.option])
        }
    }
}

/// What a key does during a scrolling capture.
enum ScrollingCommand: String, LocalCommand {
    case startStop

    static let defaultsKey = "scrollingShortcuts"
    static let takesSpaceAndReturn = true

    var title: String { String(localized: .commandStartStopCapturing) }
    var defaultShortcut: LocalShortcut? { LocalShortcut(key: "\r") }
}

/// Everything the editor can be told by a key.
enum EditorCommand: String, LocalCommand {
    static let defaultsKey = "editorShortcuts"

    case copyObject, duplicateObject, save, saveAs, copyScreenshot, upload, print, pin, addScreenshot, addScreenshotFile, increaseToolSize, decreaseToolSize,
         backgroundTool, toolMove, toolCrop, toolDraw, toolHighlighter, toolLine, toolText, toolArrow, toolCounter, toolEllipse,
         toolRedaction, toolSpotlight, toolRectangle, toolFilledRectangle

    var title: String {
        switch self {
        case .copyObject: return String(localized: .commandCopyObject)
        case .duplicateObject: return String(localized: .commandDuplicateObject)
        case .save: return String(localized: .commonSaveShort)
        case .saveAs: return String(localized: .commandSaveAs)
        case .copyScreenshot: return String(localized: .commandCopyScreenshot)
        case .upload: return String(localized: .afterCaptureUploadToCloud)
        case .print: return String(localized: .commandPrint)
        case .pin: return String(localized: .commonPinToScreen)
        case .addScreenshot: return String(localized: .commandAddScreenshot)
        case .addScreenshotFile: return String(localized: .commandAddScreenshotFile)
        case .increaseToolSize: return String(localized: .commandIncreaseToolSize)
        case .decreaseToolSize: return String(localized: .commandDecreaseToolSize)
        case .backgroundTool: return String(localized: .commandBackgroundTool)
        case .toolMove: return String(localized: .commandToolMove)
        case .toolCrop: return String(localized: .commandToolCrop)
        case .toolDraw: return String(localized: .commandToolDraw)
        case .toolHighlighter: return String(localized: .commandToolHighlighter)
        case .toolLine: return String(localized: .commandToolLine)
        case .toolText: return String(localized: .commandToolText)
        case .toolArrow: return String(localized: .commandToolArrow)
        case .toolCounter: return String(localized: .commandToolCounter)
        case .toolEllipse: return String(localized: .commandToolEllipse)
        case .toolRedaction: return String(localized: .commandToolRedaction)
        case .toolSpotlight: return String(localized: .commandToolSpotlight)
        case .toolRectangle: return String(localized: .commandToolRectangle)
        case .toolFilledRectangle: return String(localized: .commandToolFilledRectangle)
        }
    }

    var defaultShortcut: LocalShortcut? {
        let cmd: NSEvent.ModifierFlags = [.command], shiftCmd: NSEvent.ModifierFlags = [.shift, .command]
        switch self {
        case .copyObject: return LocalShortcut(key: "c", modifiers: cmd)
        case .duplicateObject: return LocalShortcut(key: "d", modifiers: cmd)
        case .save: return LocalShortcut(key: "s", modifiers: cmd)
        case .saveAs: return LocalShortcut(key: "s", modifiers: shiftCmd)
        case .copyScreenshot: return LocalShortcut(key: "c", modifiers: shiftCmd)
        case .upload: return LocalShortcut(key: "u", modifiers: cmd)
        case .print: return LocalShortcut(key: "p", modifiers: cmd)
        case .pin: return nil
        case .addScreenshot: return LocalShortcut(key: "i", modifiers: shiftCmd)
        case .addScreenshotFile: return LocalShortcut(key: "i", modifiers: cmd)
        case .increaseToolSize: return LocalShortcut(key: "=")
        case .decreaseToolSize: return LocalShortcut(key: "-")
        case .backgroundTool: return LocalShortcut(key: "b")
        case .toolMove: return LocalShortcut(key: "v")
        case .toolCrop: return LocalShortcut(key: "k")
        case .toolDraw: return LocalShortcut(key: "d")
        case .toolHighlighter: return LocalShortcut(key: "m")
        case .toolLine: return LocalShortcut(key: "l")
        case .toolText: return LocalShortcut(key: "t")
        case .toolArrow: return LocalShortcut(key: "a")
        case .toolCounter: return LocalShortcut(key: "c")
        case .toolEllipse: return LocalShortcut(key: "e")
        case .toolRedaction: return LocalShortcut(key: "p")
        case .toolSpotlight: return LocalShortcut(key: "h")
        case .toolRectangle: return LocalShortcut(key: "r")
        case .toolFilledRectangle: return LocalShortcut(key: "f")
        }
    }

    /// Commands for features this build has: Upload only while uploads work.
    func isAvailable(isCloudAvailable: Bool) -> Bool {
        switch self {
        case .upload: return isCloudAvailable
        default: return true
        }
    }

    /// The tool a tool command picks.
    var tool: Tool? {
        switch self {
        case .toolMove: return .select
        case .toolCrop: return .crop
        case .toolDraw: return .pencil
        case .toolHighlighter: return .highlighter
        case .toolLine: return .line
        case .toolText: return .text
        case .toolArrow: return .arrow
        case .toolCounter: return .counter
        case .toolEllipse: return .ellipse
        case .toolRedaction: return .redaction
        case .toolSpotlight: return .spotlight
        case .toolRectangle: return .rectangle
        case .toolFilledRectangle: return .filledRectangle
        default: return nil
        }
    }
}

/// The editor's shortcuts.
typealias LocalShortcutStore = CommandShortcutStore<EditorCommand>
/// Those used while choosing what to record.
typealias RecordingShortcutStore = CommandShortcutStore<RecordingCommand>
/// The one used during a scrolling capture.
typealias ScrollingShortcutStore = CommandShortcutStore<ScrollingCommand>

/// The shortcuts of one place's commands, stored as one dictionary. Only
/// commands whose shortcut differs from the default are stored, so new
/// defaults reach existing users.
final class CommandShortcutStore<Command: LocalCommand>: ObservableObject {
    static var defaultsKey: String { Command.defaultsKey }
    private let defaults: UserDefaults
    private let isCloudAvailable: Bool
    /// The user's changes: a shortcut, or none (NSNull in storage).
    private var overrides: [Command: LocalShortcut?] = [:]
    /// Sent after every change.
    let didChange = PassthroughSubject<Void, Never>()

    init(defaults: UserDefaults = .standard, isCloudAvailable: Bool) {
        self.defaults = defaults
        self.isCloudAvailable = isCloudAvailable
        load()
    }

    func defaultShortcut(for command: Command) -> LocalShortcut? {
        command.isAvailable(isCloudAvailable: isCloudAvailable) ? command.defaultShortcut : nil
    }

    func shortcut(for command: Command) -> LocalShortcut? {
        guard command.isAvailable(isCloudAvailable: isCloudAvailable) else { return nil }
        if let override = overrides[command] { return override }
        return command.defaultShortcut
    }

    /// Assigns `shortcut` (nil clears). A shortcut already used by another
    /// command is cleared there.
    func set(_ shortcut: LocalShortcut?, for command: Command) {
        objectWillChange.send()
        if let shortcut {
            for other in Command.allCases where other != command && self.shortcut(for: other) == shortcut {
                overrides[other] = .some(nil)
            }
        }
        overrides[command] = .some(shortcut)
        normalise()
        save()
        didChange.send()
    }

    /// The command an event types, among the available ones.
    func command(matching event: NSEvent) -> Command? {
        guard let typed = LocalShortcut(event: event) else { return nil }
        return Command.available(isCloudAvailable: isCloudAvailable).first { shortcut(for: $0) == typed }
    }

    func restoreDefaults() {
        objectWillChange.send()
        overrides = [:]
        save()
        didChange.send()
    }

    /// Drops overrides equal to the default.
    private func normalise() {
        for (command, value) in overrides where value == command.defaultShortcut {
            overrides[command] = nil
        }
    }

    private func load() {
        guard let stored = defaults.dictionary(forKey: Self.defaultsKey) else { return }
        for (raw, value) in stored {
            guard let command = Command(rawValue: raw) else { continue }
            if let dict = value as? [String: Any], let key = dict["key"] as? String, let mods = dict["modifiers"] as? NSNumber {
                overrides[command] = .some(LocalShortcut(key: key, modifiers: NSEvent.ModifierFlags(rawValue: mods.uintValue)))
            } else {
                overrides[command] = .some(nil)
            }
        }
    }

    private func save() {
        var stored: [String: Any] = [:]
        for (command, value) in overrides {
            if let value {
                stored[command.rawValue] = ["key": value.key, "modifiers": NSNumber(value: value.modifiers.rawValue)]
            } else {
                stored[command.rawValue] = "none"
            }
        }
        if stored.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else {
            defaults.set(stored, forKey: Self.defaultsKey)
        }
    }
}

/// Which editor command a key press runs, given what has the keyboard.
enum EditorShortcutRouter {
    /// nil when no command matches, or when the press belongs to text being
    /// edited: keys without Command, Option or Control are typed, and ⌘C
    /// (Copy Object) is left to the text for copying text.
    static func command(for event: NSEvent, in store: LocalShortcutStore, isTyping: Bool) -> EditorCommand? {
        guard let command = store.command(matching: event) else { return nil }
        if isTyping {
            if command == .copyObject { return nil }
            if store.shortcut(for: command)?.isTypable == true { return nil }
        }
        return command
    }
}
