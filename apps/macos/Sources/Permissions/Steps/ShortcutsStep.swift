import SwiftUI

struct ShortcutsStep: View {
    @ObservedObject var model: OnboardingModel
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 18) {
            StepHeader(symbol: OnboardingStep.shortcuts.symbol, title: "Choose your keys",
                       message: "macOS keeps ⇧⌘3, ⇧⌘4 and ⇧⌘5 until you turn them off.")
            // Both cards list the same three actions and stretch to one height.
            HStack(alignment: .top, spacing: 12) {
                ChoiceCard(title: "Replace macOS shortcuts",
                           keys: [("⇧⌘3", "Fullscreen"), ("⇧⌘4", "Area"), ("⇧⌘5", "All-In-One")],
                           isSelected: model.shortcutChoice == .replaceSystem) { model.choose(.replaceSystem) }
                ChoiceCard(title: "Keep macOS shortcuts",
                           keys: [("⌥⇧3", "Fullscreen"), ("⌥⇧4", "Area"), ("⌥⇧5", "All-In-One")],
                           isSelected: model.shortcutChoice == .alongside) { model.choose(.alongside) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if model.shortcutChoice == .replaceSystem {
                replaceDetails
            }
        }
    }

    private var replaceDetails: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label { Text("Click the button below. It opens Keyboard Shortcuts in System Settings.") } icon: { IconImage("1.circle") }
                Label { Text("Choose Screenshots in the list on the left.") } icon: { IconImage("2.circle") }
                Label { Text("Untick the entries that use ⇧⌘3, ⇧⌘4 and ⇧⌘5.") } icon: { IconImage("3.circle") }
            }
            .font(.callout)
            HStack {
                Button("Open Keyboard Shortcuts", action: actions.openKeyboardSettings)
                Spacer()
            }
            Divider()
            ForEach(SystemScreenshotKey.allCases, id: \.self) { key in
                statusRow(key)
            }
            if model.shortcutsSatisfied {
                Text("Done: the app now answers these keys.")
                    .font(.callout.weight(.medium))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.5)))
    }

    private func statusRow(_ key: SystemScreenshotKey) -> some View {
        let status = model.status(of: key)
        let (symbol, color, text): (String, Color, String) = {
            switch status {
            case .heldBySystem: return ("circle", .secondary, "still used by macOS")
            case .free: return ("circle.dotted", .secondary, "free, taking it…")
            case .yours: return ("checkmark.circle.fill", .green, "now yours")
            case .keptCustom(let own): return ("checkmark.circle", .green, "free; your own shortcut \(own) is kept")
            }
        }()
        return HStack(spacing: 8) {
            IconImage(symbol).foregroundStyle(color)
            Keycap(text: key.label)
            Text("— \(text)").font(.callout)
        }
    }
}

/// A selectable card listing a choice's keys.
private struct ChoiceCard: View {
    let title: String
    let keys: [(String, String)]
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    IconImage(isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                ForEach(keys, id: \.0) { key, label in
                    HStack(spacing: 8) {
                        Keycap(text: key)
                        Text(label).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 10).fill(.background))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: isSelected ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
