import SwiftUI

struct PermissionStep: View {
    @ObservedObject var model: OnboardingModel
    let actions: OnboardingActions

    var body: some View {
        GuidePage(title: String(localized: .onboardingPermissionTitle), message: String(localized: .onboardingPermissionMessage),
                  top: 56, gap: 26) {
            IconImage("rectangle.dashed.badge.record", weight: .medium)
                .font(.system(size: 72))
                .foregroundStyle(Color.accentColor)
                .frame(height: 84)
                .accessibilityHidden(true)
        } extra: {
            details
        }
    }

    private var details: some View {
        VStack(spacing: 14) {
            GroupBox {
                HStack(spacing: 12) {
                    statusLine
                    Spacer()
                    if !model.isGranted {
                        Button(String(localized: .onboardingPermissionGrant)) { model.grantTapped() }
                    }
                }
                .padding(6)
            }
            if model.needsRelaunch {
                Text(String(localized: .onboardingPermissionRelaunchNote))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !model.isGranted {
                Text(String(localized: .onboardingPermissionNoPromptNote))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button(String(localized: .onboardingPermissionSkip)) {
                    model.skipPermission()
                    actions.close()
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
        .padding(.top, 22)
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.isGranted ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            Text(model.isGranted ? String(localized: .onboardingPermissionAllowed) : String(localized: .onboardingPermissionNotAllowed))
                .font(.callout.weight(.medium))
        }
    }
}
