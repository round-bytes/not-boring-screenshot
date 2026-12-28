import SwiftUI

/// One question: take the screenshot shortcuts and open at login.
struct DefaultToolStep: View {
    @ObservedObject var launchAtLogin: LaunchAtLogin

    var body: some View {
        GuidePage(title: String(localized: .onboardingDefaultTitle), message: String(localized: .onboardingDefaultMessage),
                  gap: 42) {
            CommandKey()
        } extra: {
            if let error = launchAtLogin.errorMessage {
                Text(error).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center).padding(.top, 12)
            }
        }
    }
}

/// The ⌘ key of a keyboard.
private struct CommandKey: View {
    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.84))
            RoundedRectangle(cornerRadius: 17).fill(.white).frame(height: 87)
                .overlay(alignment: .bottom) {
                    HStack(alignment: .lastTextBaseline) {
                        Text(verbatim: "cmd").font(.system(size: 21))
                        Spacer()
                        IconImage("command", weight: .medium).font(.system(size: 30))
                    }
                    .foregroundStyle(Color(white: 0.45))
                    .padding(.horizontal, 11)
                    .padding(.bottom, 17)
                }
        }
        .frame(width: 110, height: 98)
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        .accessibilityHidden(true)
    }
}
