import AppKit
import KeyboardShortcuts
import SwiftUI

/// What a key press does to a recorder that is listening.
enum LocalShortcutRecording: Equatable {
    case set(LocalShortcut)
    case clear
    case cancel
    /// A combination the app keeps for itself; the recorder keeps listening.
    case refused

    /// Quit, Close, Settings, Undo and Redo stay what they are everywhere.
    static let reserved: Set<LocalShortcut> = [
        LocalShortcut(key: "q", modifiers: .command),
        LocalShortcut(key: "w", modifiers: .command),
        LocalShortcut(key: ",", modifiers: .command),
        LocalShortcut(key: "z", modifiers: .command),
        LocalShortcut(key: "z", modifiers: [.shift, .command]),
    ]

    /// Esc and Tab cancel and Delete clears, without modifiers; anything
    /// else that types a character becomes the shortcut, bare keys included.
    static func result(for event: NSEvent, takesSpaceAndReturn: Bool = false) -> LocalShortcutRecording {
        let modifiers = event.modifierFlags.intersection(LocalShortcut.relevantModifiers)
        if modifiers.isEmpty {
            switch event.keyCode {
            case 53, 48: return .cancel                   // Esc, Tab
            case 51, 117: return .clear                   // Delete, Forward Delete
            default: break
            }
        }
        guard let shortcut = LocalShortcut(event: event) else { return .refused }
        return result(for: shortcut, takesSpaceAndReturn: takesSpaceAndReturn)
    }

    static func result(for shortcut: LocalShortcut, takesSpaceAndReturn: Bool = false) -> LocalShortcutRecording {
        guard !reserved.contains(shortcut), let scalar = shortcut.key.unicodeScalars.first else { return .refused }
        // Arrows, function keys and the like: the canvas keeps the arrows,
        // and the rest have no character to show.
        if (0xF700...0xF8FF).contains(scalar.value) { return .refused }
        if takesSpaceAndReturn, [" ", "\r"].contains(shortcut.key) { return .set(shortcut) }
        // Space, Return, Tab and other invisible keys need a modifier.
        if shortcut.isTypable, CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains(scalar) {
            return .refused
        }
        return .set(shortcut)
    }
}

/// The recorder for a command of one place: click it, press a combination.
/// Built on the same search field as the global shortcuts' recorder, so the
/// two kinds of row look alike: a centred shortcut, a clear button while one
/// is set, "Record shortcut" when none is. The field is never edited as text.
/// A click starts listening; until then it never takes the keyboard, so the
/// window's own keys (⌘W, Tab) keep working. While it listens it reads key
/// presses itself and the global shortcuts are off, so a combination one of
/// them holds reaches the recorder instead of starting a capture.
final class LocalShortcutRecorderField: NSSearchField {
    static let recordTitle = String(localized: .shortcutRecorderRecord)
    static let listeningTitle = String(localized: .shortcutRecorderPress)
    private static let width: CGFloat = 130

    var shortcut: LocalShortcut? { didSet { refresh() } }
    var onChange: ((LocalShortcut?) -> Void)?
    /// Space and Return count without a modifier.
    var takesSpaceAndReturn = false
    private(set) var isRecording = false {
        didSet {
            guard isRecording != oldValue else { return }
            refresh()
            pauseGlobalShortcuts(isRecording)
        }
    }
    private var clearButton: NSButtonCell?
    /// True only while a click hands the field the keyboard.
    private var isTakingFocusFromClick = false
    private var resignKeyObserver: NSObjectProtocol?
    /// Plays the refusal sound; a test replaces it.
    var refuse: () -> Void = { if ScreenPresence.isEnabled { NSSound.beep() } }
    /// Turns the global shortcuts off while listening; a test replaces it.
    var pauseGlobalShortcuts: (Bool) -> Void = { KeyboardShortcuts.isEnabled = !$0 }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 24))
        isEditable = false
        isSelectable = false
        alignment = .center
        searchCell?.searchButtonCell = nil
        clearButton = searchCell?.cancelButtonCell
        setContentHuggingPriority(.defaultHigh, for: .vertical)
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var searchCell: NSSearchFieldCell? { cell as? NSSearchFieldCell }

    override var intrinsicContentSize: NSSize {
        NSSize(width: Self.width, height: super.intrinsicContentSize.height)
    }

    override var acceptsFirstResponder: Bool { isTakingFocusFromClick || isRecording }
    override var canBecomeKeyView: Bool { false }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if shortcut != nil, !isRecording, let cell = searchCell, cell.cancelButtonRect(forBounds: bounds).contains(point) {
            apply(.clear)
            return
        }
        isTakingFocusFromClick = true
        defer { isTakingFocusFromClick = false }
        if window?.firstResponder === self { isRecording = true } else { window?.makeFirstResponder(self) }
    }

    override func becomeFirstResponder() -> Bool {
        guard isTakingFocusFromClick, super.becomeFirstResponder() else { return false }
        isRecording = true
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
        resignKeyObserver = nil
        guard let window else {
            isRecording = false
            return
        }
        // Switching to another window or app stops listening.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }
        handle(event)
    }

    /// Command combinations arrive here before the menus see them.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording, window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        handle(event)
        return true
    }

    /// A key press while listening.
    func handle(_ event: NSEvent) {
        apply(LocalShortcutRecording.result(for: event, takesSpaceAndReturn: takesSpaceAndReturn))
    }

    private func apply(_ result: LocalShortcutRecording) {
        switch result {
        case .set(let new):
            shortcut = new
            onChange?(new)
            stop()
        case .clear:
            shortcut = nil
            onChange?(nil)
            stop()
        case .cancel:
            stop()
        case .refused:
            refuse()
        }
    }

    private func stop() {
        isRecording = false
        if window?.firstResponder === self { window?.makeFirstResponder(nil) }
    }

    private func refresh() {
        // While listening the field is empty, so "Press Shortcut" shows even
        // over a shortcut that is set; Esc brings the shortcut back.
        stringValue = isRecording ? "" : (shortcut?.displayString ?? "")
        placeholderString = isRecording ? Self.listeningTitle : Self.recordTitle
        // No clear button while empty, so the placeholder sits in the middle.
        searchCell?.cancelButtonCell = stringValue.isEmpty ? nil : clearButton
        toolTip = isRecording ? String(localized: .shortcutRecorderHint) : nil
        needsDisplay = true
    }
}

/// The recorder in a SwiftUI pane, bound to one command of the store.
struct LocalShortcutRecorder<Command: LocalCommand>: NSViewRepresentable {
    @ObservedObject var store: CommandShortcutStore<Command>
    let command: Command

    func makeNSView(context: Context) -> RecorderPlate {
        let field = LocalShortcutRecorderField()
        field.takesSpaceAndReturn = Command.takesSpaceAndReturn
        field.shortcut = store.shortcut(for: command)
        field.onChange = { [store, command] in store.set($0, for: command) }
        field.setAccessibilityLabel(command.title)
        return RecorderPlate(field: field) { [store, command] in store.shortcut(for: command) != nil }
    }

    func updateNSView(_ plate: RecorderPlate, context: Context) {
        if let field = plate.field as? LocalShortcutRecorderField, !field.isRecording { field.shortcut = store.shortcut(for: command) }
        plate.refresh()
    }
}
