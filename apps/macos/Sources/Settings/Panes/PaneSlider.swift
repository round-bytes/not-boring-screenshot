import AppKit
import SwiftUI

/// A slider at the pane's shared control width with names under it, spread
/// from one end to the other.
struct PaneSlider: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// With one, the slider shows its stops.
    var step: Double?
    let captions: [String]

    init(_ name: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, captions: [String]) {
        self.name = name
        _value = value
        self.range = range
        self.step = step
        self.captions = captions
    }

    var body: some View {
        VStack(spacing: 2) {
            Group {
                if let step {
                    Slider(value: $value, in: range, step: step) { Text(name) }
                } else {
                    Slider(value: $value, in: range) { Text(name) }
                }
            }
            .labelsHidden()
            HStack {
                ForEach(Array(captions.enumerated()), id: \.offset) { index, caption in
                    if index > 0 { Spacer() }
                    Text(caption)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .frame(width: paneControlWidth)
    }
}

/// A small field for a whole number. What is typed counts when the field is
/// left or Return is pressed, moved into the range; anything else is put
/// back.
struct PaneNumberField: NSViewRepresentable {
    let name: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    init(_ name: String, value: Binding<Int>, in range: ClosedRange<Int>) {
        self.name = name
        _value = value
        self.range = range
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: "")
        field.alignment = .right
        field.delegate = context.coordinator
        field.setAccessibilityLabel(name)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil { field.stringValue = String(value) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextField, context: Context) -> CGSize? {
        CGSize(width: 44, height: nsView.intrinsicContentSize.height)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaneNumberField

        init(_ parent: PaneNumberField) { self.parent = parent }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let typed = Int(field.stringValue.trimmingCharacters(in: .whitespaces))
            let value = typed.map { min(max($0, parent.range.lowerBound), parent.range.upperBound) } ?? parent.value
            if value != parent.value { parent.value = value }
            field.stringValue = String(value)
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
