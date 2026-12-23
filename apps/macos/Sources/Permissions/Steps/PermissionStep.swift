import SwiftUI

struct PermissionStep: View {
    @ObservedObject var model: OnboardingModel
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 18) {
            StepHeader(symbol: OnboardingStep.permission.symbol, title: "Allow Screen Recording",
                       message: "macOS asks for this before any app can read what's on screen. Captures stay on your Mac.")
            GroupBox {
                HStack(spacing: 12) {
                    statusLine
                    Spacer()
                    if !model.isGranted {
                        Button("Grant…") { model.grantTapped() }
                    }
                }
                .padding(6)
            }
            if model.needsRelaunch {
                Text("macOS applies the permission when the app restarts. The guide continues from here after the relaunch.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !model.isGranted {
                Text("If no prompt appears, Grant… opens System Settings › Privacy & Security › Screen & System Audio Recording; turn the app on there. macOS asks you to confirm again from time to time.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Skip for now") {
                    model.skipPermission()
                    actions.close()
                }
                .buttonStyle(.link)
                .font(.callout)
            }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(model.isGranted ? Color.green : Color.orange)
                .frame(width: 9, height: 9)
            Text(model.isGranted ? "Screen Recording is allowed" : "Screen Recording is not allowed yet")
                .font(.callout.weight(.medium))
        }
    }
}
