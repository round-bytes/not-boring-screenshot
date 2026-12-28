import SwiftUI

struct WelcomeStep: View {
    var body: some View {
        GuidePage(title: String(localized: .onboardingWindowTitle), message: String(localized: .onboardingWelcomeMessage)) {
            GuideAppIcon()
        } extra: {
            EmptyView()
        }
    }
}
