import AppKit

/// All-In-One's left panel: one button per mode, a symbol above its name.
@MainActor
final class ModePanel: CapturePanel {
    /// A button was clicked, with the event's modifiers.
    var onPick: ((AllInOneMode, NSEvent.ModifierFlags?) -> Void)?
    let buttons: [ModeButton]

    /// The mode shown as the one Return performs; nil for none.
    var highlighted: AllInOneMode? {
        didSet { buttons.forEach { $0.isLit = $0.mode == highlighted } }
    }

    init() {
        let groups = AllInOneMode.groups.map { $0.map(ModeButton.init) }
        buttons = groups.flatMap { $0 }
        super.init(content: SymbolRow(groups))
        for button in buttons {
            button.onPress = { [weak self, mode = button.mode] in self?.onPick?(mode, NSApp.currentEvent?.modifierFlags) }
        }
    }

    func button(for mode: AllInOneMode) -> ModeButton? { buttons.first { $0.mode == mode } }
}

/// One mode's button, lit when highlighted.
@MainActor
final class ModeButton: SymbolButton {
    let mode: AllInOneMode

    init(mode: AllInOneMode) {
        self.mode = mode
        super.init(title: mode.title, role: mode.role, key: mode.key.uppercased())
    }
}
