import AppKit
import SwiftUI

/// A slider with names under it, spread from one end to the other; an empty
/// one leaves its stop unnamed.
struct PaneSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// With one, the slider shows its stops.
    var step: Double?
    let captions: [String]
    let width: CGFloat

    init(_ name: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, captions: [String] = [], width: CGFloat = paneControlWidth) {
        self.name = name
        _value = value
        self.range = range
        self.step = step
        self.captions = captions
        self.width = width
    }

    var body: some View {
        VStack(spacing: 5) {
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step) { Text(name) }
                } else {
                    Slider(value: $value, in: range) { Text(name) }
                }
            }
            .labelsHidden()
            if !captions.isEmpty {
                ZStack {
                    ForEach(Array(captions.enumerated()), id: \.offset) { index, caption in
                        let part = CGFloat(index) / CGFloat(max(captions.count - 1, 1))
                        // The first and last stay within the ends, the others stand under their stops.
                        Text(caption).fixedSize()
                            .frame(width: width, alignment: index == 0 ? .leading : index == captions.count - 1 ? .trailing : .center)
                            .offset(x: index == 0 || index == captions.count - 1 ? 0 : (part - 0.5) * (width - 20))
                    }
                }
                .font(.subheadline)
                .accessibilityHidden(true)
            }
        }
        .frame(width: width)
    }
}

/// A small field for a whole number. What is typed counts when the field is
/// left or Return is pressed, moved into the range; anything else is put
/// back. A live one counts every number in the range as it is typed.
struct PaneNumberField: NSViewRepresentable {
    let name: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let isLive: Bool
    let width: CGFloat

    init(_ name: String, value: Binding<Int>, in range: ClosedRange<Int>, isLive: Bool = false, width: CGFloat = 47) {
        self.name = name
        self.isLive = isLive
        self.width = width
        _value = value
        self.range = range
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: "")
        field.alignment = .center
        field.delegate = context.coordinator
        field.setAccessibilityLabel(name)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // What is being typed stays, unless the number was changed elsewhere.
        guard field.currentEditor() == nil || value != context.coordinator.known else { return }
        context.coordinator.known = value
        field.stringValue = String(value)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        CGSize(width: width, height: nsView.intrinsicContentSize.height)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaneNumberField
        /// The number as this field last showed or set it.
        var known: Int?

        init(_ parent: PaneNumberField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard parent.isLive, let field = notification.object as? NSTextField,
                  let typed = Int(field.stringValue.trimmingCharacters(in: .whitespaces)), parent.range.contains(typed), typed != parent.value else { return }
            set(typed)
        }

        private func set(_ value: Int) {
            parent.value = value
            known = parent.value
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let typed = Int(field.stringValue.trimmingCharacters(in: .whitespaces))
            let value = typed.map { min(max($0, parent.range.lowerBound), parent.range.upperBound) } ?? parent.value
            if value != parent.value { set(value) }
            // What it became: some values are rounded.
            field.stringValue = String(parent.value)
        }
    }
}

/// A colour well for a colour kept as "#RRGGBB".
struct HexColorWell: View {
    @Binding var hex: String
    /// For a text that is no colour.
    let fallback: String

    var body: some View {
        ColorPicker(String(localized: .commonColor), selection: Binding(get: { HexColor.color(hex) ?? HexColor.color(fallback) ?? .black },
                                                set: { hex = HexColor.text(NSColor(cgColor: $0) ?? .black) ?? fallback }),
                    supportsOpacity: false)
            .labelsHidden()
    }
}
