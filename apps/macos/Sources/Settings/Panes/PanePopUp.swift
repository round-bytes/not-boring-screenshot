import AppKit
import SwiftUI

/// A standard pop-up button at the pane's shared control width, so every
/// popup in a pane has the same size whatever its longest title. (SwiftUI's
/// `Picker` sizes a popup to its content.)
struct PanePopUp<Value: Hashable>: NSViewRepresentable {
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    /// Called after the user picks an item (not when `selection` changes in code).
    var onPick: ((Value) -> Void)?

    init(selection: Binding<Value>, options: [(title: String, value: Value)], onPick: ((Value) -> Void)? = nil) {
        _selection = selection
        self.options = options
        self.onPick = onPick
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.picked(_:))
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let titles = options.map(\.title)
        if button.itemTitles != titles {
            button.removeAllItems()
            button.addItems(withTitles: titles)
        }
        if let index = options.firstIndex(where: { $0.value == selection }) {
            button.selectItem(at: index)
        }
        button.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: paneControlWidth, height: nsView.intrinsicContentSize.height)
    }

    final class Coordinator: NSObject {
        var parent: PanePopUp

        init(_ parent: PanePopUp) { self.parent = parent }

        @MainActor @objc func picked(_ sender: NSPopUpButton) {
            let index = sender.indexOfSelectedItem
            guard parent.options.indices.contains(index) else { return }
            let value = parent.options[index].value
            parent.selection = value
            parent.onPick?(value)
            // A pick that did not change the selection (a cancelled "Other…")
            // shows the selection again.
            if let current = parent.options.firstIndex(where: { $0.value == parent.selection }) {
                sender.selectItem(at: current)
            }
        }
    }
}

extension PanePopUp where Value: CaseIterable & RawRepresentable, Value.AllCases: RandomAccessCollection {
    /// Every case of a settings enum, titled by `title`.
    init(selection: Binding<Value>, title: @escaping (Value) -> String, onPick: ((Value) -> Void)? = nil) {
        self.init(selection: selection, options: Value.allCases.map { (title($0), $0) }, onPick: onPick)
    }
}
