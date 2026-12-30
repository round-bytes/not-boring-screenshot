import AppKit
import SwiftUI

/// What the guide's views ask the window and the app to do.
struct OnboardingActions {
    /// Starts a fresh process (the permission applies to new processes).
    let relaunch: () -> Void
    let openKeyboardSettings: () -> Void
    /// Opens the Cloud settings.
    let setUpCloud: () -> Void
    let learnAboutCloud: () -> Void
    /// Closes the window (the last step, or Skip for now).
    let close: () -> Void
}

/// The welcome guide: one screen at a time in a window of one size, with what
/// moves on at the bottom.
struct OnboardingView: View {
    static let size = CGSize(width: 500, height: 530)
    private static let footerHeight: CGFloat = 77

    @ObservedObject var model: OnboardingModel
    let actions: OnboardingActions
    @StateObject private var launchAtLogin = LaunchAtLogin()

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.step {
                case .welcome: WelcomeStep()
                case .permission: PermissionStep(model: model, actions: actions)
                case .defaultTool: DefaultToolStep(launchAtLogin: launchAtLogin)
                case .systemKeys: SystemKeysStep(model: model, actions: actions)
                case .launchAtLogin: LaunchAtLoginStep(launchAtLogin: launchAtLogin)
                case .desktopIcons: DesktopIconsStep(settings: model.settings)
                case .cloud: CloudStep(actions: actions)
                case .tweak: TweakStep()
                case .ready: ReadyStep(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            HStack(spacing: 20) { footer }
                .frame(maxWidth: .infinity)
                .frame(height: Self.footerHeight)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        // The window's buttons lie over the content; there is no title bar.
        .ignoresSafeArea()
        // Esc closes the window; the step is kept as with the close button.
        .closesOnEscape { actions.close() }
    }

    @ViewBuilder
    private var footer: some View {
        switch model.step {
        case .welcome:
            primary(String(localized: .onboardingWelcomeStart)) { model.advance() }
        case .permission:
            if model.needsRelaunch {
                primary(String(localized: .onboardingRelaunch)) {
                    model.willRelaunch()
                    actions.relaunch()
                }
            } else {
                primary(String(localized: .onboardingContinue)) { model.advance() }
                    .disabled(!model.canContinue)
            }
        case .defaultTool:
            secondary(String(localized: .onboardingDefaultNo)) {
                model.choose(.alongside)
                model.advance()
            }
            primary(String(localized: .commonYes)) {
                let wasRefused = launchAtLogin.errorMessage != nil
                model.choose(.replaceSystem)
                if !launchAtLogin.isEnabled { launchAtLogin.set(true) }
                // A refusal to open at login is shown once, then passed.
                if launchAtLogin.errorMessage == nil || wasRefused { model.advance() }
            }
        case .systemKeys:
            secondary(String(localized: .commonLater)) { model.advance() }
            primary(String(localized: .commonDone)) { model.advance() }
        case .launchAtLogin:
            secondary(String(localized: .commonNo)) {
                if launchAtLogin.isEnabled { launchAtLogin.set(false) }
                model.advance()
            }
            primary(String(localized: .commonYes)) {
                if !launchAtLogin.isEnabled { launchAtLogin.set(true) }
                // A refusal stays on screen to be read; No moves on.
                if launchAtLogin.errorMessage == nil { model.advance() }
            }
        case .desktopIcons:
            primary(String(localized: .onboardingNext)) { model.advance() }
        case .cloud:
            secondary(String(localized: .commonLater)) { model.advance() }
        case .tweak:
            primary(String(localized: .onboardingTweakGotIt)) { model.advance() }
        case .ready:
            primary(String(localized: .onboardingReadyDone)) {
                model.finish()
                actions.close()
            }
        }
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(GuideButtonStyle(isPrimary: true))
            .keyboardShortcut(.defaultAction)
    }

    private func secondary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(GuideButtonStyle())
    }
}

/// The guide's pill buttons; a longer title makes a wider pill.
struct GuideButtonStyle: ButtonStyle {
    var isPrimary = false
    var minimumWidth: CGFloat = 120

    func makeBody(configuration: Configuration) -> some View {
        Pill(configuration: configuration, isPrimary: isPrimary, minimumWidth: minimumWidth)
    }

    private struct Pill: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let isPrimary: Bool
        let minimumWidth: CGFloat

        var body: some View {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 18)
                .frame(minWidth: minimumWidth, minHeight: 33)
                .foregroundStyle(isPrimary ? Color.white : Color.primary)
                .background(Capsule().fill(isPrimary ? Color.accentColor : Color.primary.opacity(0.1)))
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
                .contentShape(Capsule())
        }
    }
}

/// A screen of the guide: a picture, a title, a sentence or two, and what
/// else the step asks.
struct GuidePage<Art: View, Extra: View>: View {
    let title: String
    let message: String
    /// From the window's top edge to the picture, and from there to the title.
    var top: CGFloat = 117
    var gap: CGFloat = 38
    @ViewBuilder var art: Art
    @ViewBuilder var extra: Extra

    var body: some View {
        VStack(spacing: 0) {
            art
            Text(title)
                .font(.system(size: 26, weight: .bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, gap)
            Text(message)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .padding(.top, 14)
            extra
        }
        .padding(.top, top)
        .padding(.horizontal, 32)
    }
}

/// The app's own icon at the size the guide shows it.
struct GuideAppIcon: View {
    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: 104, height: 104)
            .accessibilityHidden(true)
    }
}
