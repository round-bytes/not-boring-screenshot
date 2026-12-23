import AppKit
import SwiftUI

struct WelcomeStep: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            Text(MainMenu.appName)
                .font(.largeTitle.weight(.semibold))
            Text("Capture, mark up and share what's on your screen.")
                .foregroundStyle(.secondary)
            Text("This short guide sets up the one permission the app needs and the keys you capture with, then lets you try it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
    }
}
