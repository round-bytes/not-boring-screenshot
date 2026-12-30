import Carbon.HIToolbox
import Foundation
import KeyboardShortcuts

/// The capture shortcuts with Control added. On macOS ⌃⇧⌘4 is ⇧⌘4 "to the
/// clipboard"; the same holds for whatever keys the user gave each capture.
enum ControlCopyChords {
    struct Chord: Equatable {
        let name: KeyboardShortcuts.Name
        let keyCode: Int
        /// Carbon modifier bits, Control included.
        let modifiers: Int
    }

    /// One chord per assigned shortcut that has no Control of its own. A
    /// chord that is already one of the user's shortcuts is left out: their
    /// own assignment wins.
    static func chords(for shortcuts: [(name: KeyboardShortcuts.Name, shortcut: KeyboardShortcuts.Shortcut?)]) -> [Chord] {
        let taken = Set(shortcuts.compactMap { $0.shortcut }.map { Key(code: $0.carbonKeyCode, modifiers: $0.carbonModifiers) })
        var seen = Set<Key>()
        var result: [Chord] = []
        for (name, shortcut) in shortcuts {
            guard let shortcut, shortcut.carbonModifiers & controlKey == 0 else { continue }
            let key = Key(code: shortcut.carbonKeyCode, modifiers: shortcut.carbonModifiers | controlKey)
            guard !taken.contains(key), seen.insert(key).inserted else { continue }
            result.append(Chord(name: name, keyCode: key.code, modifiers: key.modifiers))
        }
        return result
    }

    private struct Key: Hashable {
        let code: Int
        let modifiers: Int
    }
}

/// Registers system-wide key chords.
protocol ChordRegistering: AnyObject {
    /// Replaces every chord registered before.
    func register(_ chords: [(keyCode: Int, modifiers: Int, action: () -> Void)])
}

/// Carbon hot keys under our own signature, beside the ones
/// KeyboardShortcuts registers. A hot key needs no permission.
final class CarbonChordHotKeys: ChordRegistering {
    static let controlCopySignature: OSType = 0x4E42_5343   // "NBSC"
    static let scrollingSignature: OSType = 0x4E42_5353     // "NBSS"
    static let previewSignature: OSType = 0x4E42_5350       // "NBSP"
    /// Tells its keys from those of every other holder in the app: a key
    /// press is offered to all of them.
    private let signature: OSType
    private var hotKeys: [EventHotKeyRef] = []
    private var actions: [UInt32: () -> Void] = [:]
    private var eventHandler: EventHandlerRef?

    init(signature: OSType = controlCopySignature) { self.signature = signature }

    deinit {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    func register(_ chords: [(keyCode: Int, modifiers: Int, action: () -> Void)]) {
        hotKeys.forEach { UnregisterEventHotKey($0) }
        hotKeys = []
        actions = [:]
        guard !chords.isEmpty else { return }
        installHandlerIfNeeded()
        for (index, chord) in chords.enumerated() {
            let id = UInt32(index + 1)
            var ref: EventHotKeyRef?
            // A chord another app already holds fails here and is skipped.
            let status = RegisterEventHotKey(UInt32(chord.keyCode), UInt32(chord.modifiers),
                                             EventHotKeyID(signature: signature, id: id),
                                             GetEventDispatcherTarget(), 0, &ref)
            guard status == noErr, let ref else { continue }
            hotKeys.append(ref)
            actions[id] = chord.action
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            // Hot keys with another signature belong to another handler.
            let keys = Unmanaged<CarbonChordHotKeys>.fromOpaque(userData).takeUnretainedValue()
            let number = id.id
            guard status == noErr, id.signature == keys.signature, keys.actions[number] != nil else { return OSStatus(eventNotHandledErr) }
            DispatchQueue.main.async { keys.actions[number]?() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }
}

/// Keeps the Control variants of the capture shortcuts registered, following
/// every change to the shortcuts themselves.
@MainActor
final class ControlCopyShortcuts {
    private let registrar: ChordRegistering
    private let shortcuts: @MainActor () -> [(name: KeyboardShortcuts.Name, shortcut: KeyboardShortcuts.Shortcut?)]
    private var actions: [KeyboardShortcuts.Name: () -> Void] = [:]
    private var registered: [ControlCopyChords.Chord]?
    private var observer: NSObjectProtocol?

    /// True takes every variant away until it is false again. Carbon hot
    /// keys swallow their key press, so a recorder could not hear ⌃⇧⌘4 while
    /// it is registered, and a menu that is open would buffer the press
    /// until it closes.
    var isPaused = false {
        didSet {
            guard isPaused != oldValue else { return }
            if isPaused {
                registrar.register([])
            } else {
                registered = nil
                sync()
            }
        }
    }

    init(registrar: ChordRegistering = CarbonChordHotKeys(),
         shortcuts: @escaping @MainActor () -> [(name: KeyboardShortcuts.Name, shortcut: KeyboardShortcuts.Shortcut?)] = {
             KeyboardShortcuts.Name.captureNames.map { ($0, KeyboardShortcuts.getShortcut(for: $0)) }
         }) {
        self.registrar = registrar
        self.shortcuts = shortcuts
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// `actions` run when a name's shortcut is pressed with Control added.
    func start(_ actions: [KeyboardShortcuts.Name: () -> Void]) {
        self.actions = actions
        sync()
        guard observer == nil else { return }
        // Shortcuts live in the user defaults; any change there may be one.
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync() }
        }
    }

    /// Registers again when the set of chords has changed; nothing while
    /// paused.
    func sync() {
        guard !isPaused else { return }
        let chords = ControlCopyChords.chords(for: shortcuts()).filter { actions[$0.name] != nil }
        guard chords != registered else { return }
        registered = chords
        registrar.register(chords.map { chord in
            (chord.keyCode, chord.modifiers, { [weak self] in
                MainActor.assumeIsolated { self?.actions[chord.name]?() }
            })
        })
    }
}
