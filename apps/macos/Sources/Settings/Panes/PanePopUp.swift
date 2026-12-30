import AppKit
import SwiftUI

/// A standard pop-up button, as wide as its longest title or as `width`.
struct PanePopUp<Value: Hashable>: NSViewRepresentable {
    @Binding var selection: Value
    let options: [(title: String, value: Value)]
    var width: CGFloat?
    /// The small picture before a title.
    var image: ((Value) -> NSImage?)?
    /// Called after the user picks an item (not when `selection` changes in code).
    var onPick: ((Value) -> Void)?

    init(selection: Binding<Value>, options: [(title: String, value: Value)], width: CGFloat? = nil, image: ((Value) -> NSImage?)? = nil,
         onPick: ((Value) -> Void)? = nil) {
        _selection = selection
        self.options = options
        self.width = width
        self.image = image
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
            for (item, option) in zip(button.itemArray, options) { item.image = image?(option.value) }
        }
        if let index = options.firstIndex(where: { $0.value == selection }) {
            button.selectItem(at: index)
        }
        button.isEnabled = context.environment.isEnabled
        let size: NSControl.ControlSize = switch context.environment.controlSize {
        case .mini: .mini
        case .small: .small
        case .large, .extraLarge: .large
        default: .regular
        }
        if #available(macOS 26, *) { button.borderShape = .roundedRectangle }
        if button.controlSize != size {
            button.controlSize = size
            button.font = .systemFont(ofSize: size == .small ? NSFont.smallSystemFontSize : NSFont.systemFontSize)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: width ?? nsView.intrinsicContentSize.width, height: nsView.intrinsicContentSize.height)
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
    init(selection: Binding<Value>, title: @escaping (Value) -> String, width: CGFloat? = nil, onPick: ((Value) -> Void)? = nil) {
        self.init(selection: selection, options: Value.allCases.map { (title($0), $0) }, width: width, onPick: onPick)
    }
}
