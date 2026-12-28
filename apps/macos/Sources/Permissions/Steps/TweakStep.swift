import SwiftUI

struct TweakStep: View {
    var body: some View {
        GuidePage(title: String(localized: .onboardingTweakTitle), message: String(localized: .onboardingTweakMessage)) {
            IconImage("gearshape.fill", weight: .regular)
                .font(.system(size: 92))
                .foregroundStyle(LinearGradient(colors: [Color(white: 0.85), Color(white: 0.6)], startPoint: .top,
                                                endPoint: .bottom))
                .frame(height: 104)
                .accessibilityHidden(true)
        } extra: {
            EmptyView()
        }
    }
}
