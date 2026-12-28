import SwiftUI

struct LaunchAtLoginStep: View {
    @ObservedObject var launchAtLogin: LaunchAtLogin

    var body: some View {
        GuidePage(title: String(localized: .onboardingLoginTitle), message: String(localized: .onboardingLoginMessage)) {
            GuideAppIcon()
        } extra: {
            if let error = launchAtLogin.errorMessage {
                Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center).padding(.top, 12)
            }
        }
    }
}
