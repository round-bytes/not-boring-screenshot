import AppKit
import SwiftUI

/// What the guide's views ask the window to do.
struct OnboardingActions {
    /// Starts a fresh process (the permission applies to new processes).
    let relaunch: () -> Void
    let openKeyboardSettings: () -> Void
    /// Closes the window (Done, or Skip for now).
    let close: () -> Void
}

/// The welcome guide: one step at a time, Back, step dots and Continue at
/// the bottom.
struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.step {
                case .welcome: WelcomeStep()
                case .permission: PermissionStep(model: model, actions: actions)
                case .shortcuts: ShortcutsStep(model: model, actions: actions)
                case .tryIt: TryItStep(model: model)
                case .finish: FinishStep(settings: model.settings)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .padding(.bottom, 20)

            Divider()
            footer
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .frame(width: 560)
        // Esc closes the window; the step is kept as with the close button.
        .closesOnEscape { actions.close() }
    }

    private var footer: some View {
        HStack {
            Button("Back") { model.back() }
                .opacity(model.canGoBack ? 1 : 0)
                .disabled(!model.canGoBack)
            Spacer()
            StepDots(current: model.step)
            Spacer()
            if model.showsContinueAnyway {
                Button("Continue Anyway") { model.forceAdvance() }
            }
            primaryButton
        }
    }

    @ViewBuilder
    private var primaryButton: some View {
        if model.step == .permission && model.needsRelaunch {
            Button("Relaunch to Continue") {
                model.willRelaunch()
                actions.relaunch()
            }
            .keyboardShortcut(.defaultAction)
        } else {
            Button(model.continueTitle) {
                if model.step == .finish {
                    model.finish()
                    actions.close()
                } else {
                    model.advance()
                }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!model.canContinue)
        }
    }
}

/// One dot per step; the current one in the accent colour.
struct StepDots: View {
    let current: OnboardingStep

    var body: some View {
        HStack(spacing: 7) {
            ForEach(OnboardingStep.allCases, id: \.self) { step in
                Circle()
                    .fill(step == current ? Color.accentColor : Color.secondary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \((OnboardingStep.allCases.firstIndex(of: current) ?? 0) + 1) of \(OnboardingStep.allCases.count)")
    }
}

/// The top of every step: a symbol, a title and a sentence or two.
struct StepHeader: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            IconImage(symbol, weight: .semibold)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Color(nsColor: Brand.accent))
                .frame(height: 48)
            Text(title)
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Text drawn like a key on a keyboard.
struct Keycap: View {
    let text: String
    var large = false

    var body: some View {
        Text(text)
            .font(large ? .system(size: 28, weight: .medium, design: .rounded) : .system(.body, design: .rounded).weight(.medium))
            .padding(.horizontal, large ? 14 : 7)
            .padding(.vertical, large ? 8 : 2)
            .background(RoundedRectangle(cornerRadius: large ? 10 : 5).fill(.quaternary))
            .overlay(RoundedRectangle(cornerRadius: large ? 10 : 5).strokeBorder(.separator))
    }
}
