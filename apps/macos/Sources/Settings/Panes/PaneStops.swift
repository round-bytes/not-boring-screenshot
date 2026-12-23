import AppKit
import SwiftUI

/// A slider with one stop per case of a settings enum, named underneath, at
/// the pane's shared control width. The setting changes when the knob is let
/// go, not at every stop it passes.
struct PaneStops<Value: CaseIterable & Hashable>: View where Value.AllCases: RandomAccessCollection {
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        let stops = Array(Value.allCases)
        VStack(spacing: 2) {
            StopSlider(index: Binding(get: { stops.firstIndex(of: selection) ?? 0 }, set: { selection = stops[$0] }), titles: stops.map(title))
            // Each name is centred on its stop: the first and last stops sit
            // half a knob in from the slider's ends.
            HStack(spacing: 0) {
                ForEach(Array(stops.enumerated()), id: \.offset) { index, stop in
                    if index > 0 { Spacer(minLength: 0) }
                    Text(title(stop)).fixedSize().frame(width: 0)
                }
            }
            .padding(.horizontal, stopInset)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
        .frame(width: paneControlWidth)
    }
}

private let stopInset: CGFloat = 10

private struct StopSlider: NSViewRepresentable {
    @Binding var index: Int
    let titles: [String]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: 0, minValue: 0, maxValue: Double(titles.count - 1), target: context.coordinator,
                              action: #selector(Coordinator.moved(_:)))
        slider.isContinuous = false
        slider.numberOfTickMarks = titles.count
        slider.allowsTickMarkValuesOnly = true
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.parent = self
        slider.integerValue = index
        slider.setAccessibilityValueDescription(titles[index])
    }

    final class Coordinator: NSObject {
        var parent: StopSlider
        init(_ parent: StopSlider) { self.parent = parent }
        @MainActor @objc func moved(_ sender: NSSlider) { parent.index = min(max(sender.integerValue, 0), parent.titles.count - 1) }
    }
}
