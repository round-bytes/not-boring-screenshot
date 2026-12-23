import SwiftUI

/// What the thumbnail can do, shown once the first capture arrives.
enum TryItLegend {
    static let rows: [(symbol: String, text: String)] = [
        ("hand.point.up.left", "Drag it into another app"),
        ("doc.on.doc", "Copy to the clipboard"),
        ("square.and.arrow.down", "Save to your folder"),
        ("pencil", "Annotate: arrows, text, blur"),
        ("pin", "Pin it above your windows"),
    ]
}

struct TryItStep: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        VStack(spacing: 16) {
            if model.tryItDone {
                StepHeader(symbol: "checkmark.circle", title: "That's a capture.",
                           message: "Hover the thumbnail in the corner of your screen for its actions.")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(TryItLegend.rows, id: \.symbol) { row in
                        Label { Text(row.text) } icon: { IconImage(row.symbol) }
                    }
                }
                .font(.callout)
            } else {
                StepHeader(symbol: OnboardingStep.tryIt.symbol, title: "Try it", message: instruction)
                if let key = model.tryItShortcut {
                    Keycap(text: key, large: true)
                }
            }
        }
    }

    private var instruction: String {
        model.tryItShortcut == nil
            ? "Choose Capture Area from the menu bar icon, then drag across anything."
            : "Press these keys, then drag across anything."
    }
}
