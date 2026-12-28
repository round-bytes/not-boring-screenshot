import AppKit
import SwiftUI

/// How to turn off macOS's own screenshot shortcuts, so the app can have them.
struct SystemKeysStep: View {
    @ObservedObject var model: OnboardingModel
    let actions: OnboardingActions

    var body: some View {
        VStack(alignment: .leading, spacing: 29) {
            row(1, String(localized: .onboardingSystemOpen)) {
                systemIcon("/System/Applications/System Settings.app")
            }
            row(2, String(localized: .onboardingSystemKeyboard)) { keyboardTile }
            row(3, String(localized: .onboardingSystemChoose)) {
                systemIcon("/System/Applications/Utilities/Screenshot.app")
            }
            row(4, String(localized: .onboardingSystemUntick)) { turnedOffBoxes }
            if model.areSystemKeysTaken {
                HStack(spacing: 8) {
                    IconImage("checkmark.circle.fill")
                    Text(String(localized: .onboardingSystemAnswered))
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.green)
                .padding(.leading, 63)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 87)
        .padding(.leading, 41)
        .padding(.trailing, 28)
        // The link in the first line opens the Keyboard Shortcuts settings.
        .environment(\.openURL, OpenURLAction { _ in
            actions.openKeyboardSettings()
            return .handled
        })
    }

    private func row(_ number: Int, _ markdown: String, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 17) {
            icon()
                .frame(width: 46, height: 46)
                .accessibilityHidden(true)
            (Text(verbatim: "\(number).  ") + Text(emphasized(markdown)))
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The catalog marks what to look for with **bold** and links with
    /// Markdown; bold words are drawn in the primary color.
    private func emphasized(_ markdown: String) -> AttributedString {
        guard var text = try? AttributedString(markdown: markdown) else { return AttributedString(markdown) }
        for run in text.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            text[run.range].foregroundColor = .primary
        }
        return text
    }

    private func systemIcon(_ path: String) -> some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
    }

    private var keyboardTile: some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(Color(white: 0.55))
            .overlay(IconImage("keyboard.fill").font(.system(size: 19)).foregroundStyle(.white))
            .padding(4)
    }

    /// A ticked box giving way to an empty one.
    private var turnedOffBoxes: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(Color.accentColor)
                .overlay(IconImage("checkmark").font(.system(size: 12)).foregroundStyle(.white))
                .frame(width: 21, height: 21)
                .offset(x: -8, y: -8)
            RoundedRectangle(cornerRadius: 5).fill(Color(white: 0.4))
                .frame(width: 21, height: 21)
                .offset(x: 8, y: 7)
            IconImage("arrow.turn.down.right").font(.system(size: 11)).foregroundStyle(.primary)
                .offset(x: -8, y: 11)
        }
    }
}
