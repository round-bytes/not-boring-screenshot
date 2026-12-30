import SwiftUI

struct CloudStep: View {
    let actions: OnboardingActions

    var body: some View {
        GuidePage(title: String(localized: .onboardingCloudTitle), message: String(localized: .onboardingCloudMessage),
                  top: 80, gap: 30) {
            ZStack {
                IconImage("cloud.fill", weight: .regular)
                    .font(.system(size: 84))
                    .foregroundStyle(Color.accentColor)
                IconImage("arrow.up")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .offset(y: 8)
            }
            .frame(height: 100)
            .accessibilityHidden(true)
        } extra: {
            Button(String(localized: .onboardingCloudLearnMore), action: actions.learnAboutCloud)
                .buttonStyle(.link)
                .font(.system(size: 13))
                .padding(.top, 14)
            Button(String(localized: .onboardingCloudConnectDrive), action: actions.setUpCloud)
                .buttonStyle(GuideButtonStyle(isPrimary: true))
                .padding(.top, 30)
        }
    }
}
