import CoreGraphics
import Foundation

/// The keys of a scrolling capture. The app beneath has the keyboard, so they
/// are taken from the whole system, and only for as long as it goes on.
@MainActor
final class SessionKeys {
    private let chords: ChordRegistering
    private let escape: CancelKeyRegistering
    private let isDown: (Int) -> Bool
    private let later: Later.Runner
    /// Since when they are held; tells one capture's from the next one's.
    private var id = 0
    /// Start/Stop is still down from starting: it repeats, and is not Done.
    private var isStillDown = false

    init(chords: ChordRegistering = CarbonChordHotKeys(signature: CarbonChordHotKeys.scrollingSignature),
         escape: CancelKeyRegistering = EscapeHotKey(),
         isDown: @escaping (Int) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) },
         later: @escaping Later.Runner = Later.onMain) {
        self.chords = chords
        self.escape = escape
        self.isDown = isDown
        self.later = later
    }

    /// Nobody else may hold Esc at this moment.
    func hold(startStop: LocalShortcut?, onStartStop: @escaping () -> Void, onEscape: @escaping () -> Void) {
        id += 1
        escape.enable(onEscape)
        guard let startStop else { return }
        let codes = KeyLayout.codes(for: startStop)
        waitUntilUp(codes, id)
        let modifiers = KeyLayout.carbonModifiers(startStop.modifiers)
        chords.register(codes.map { code in
            (code, modifiers, { [weak self] in
                MainActor.assumeIsolated { if self?.isStillDown == false { onStartStop() } }
            })
        })
    }

    func release() {
        id += 1
        escape.disable()
        chords.register([])
    }

    private func waitUntilUp(_ codes: [Int], _ id: Int) {
        guard id == self.id else { return }
        isStillDown = codes.contains(where: isDown)
        if isStillDown { later(0.05) { [weak self] in MainActor.assumeIsolated { self?.waitUntilUp(codes, id) } } }
    }
}
