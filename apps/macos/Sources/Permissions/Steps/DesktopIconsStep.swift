import SwiftUI

struct DesktopIconsStep: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        GuidePage(title: String(localized: .onboardingDesktopTitle), message: String(localized: .onboardingDesktopMessage),
                  top: 92, gap: 46) {
            DesktopIconsPicture()
        } extra: {
            Toggle(String(localized: .settingsGeneralHideWhileCapturing), isOn: $settings.hideDesktopIconsWhileCapturing)
                .toggleStyle(.switch)
                .controlSize(.large)
                .labelsHidden()
                .padding(.top, 40)
        }
    }
}

/// A desktop with its files on the left half and cleared on the right.
private struct DesktopIconsPicture: View {
    var body: some View {
        HStack(spacing: 2) {
            VStack(spacing: 9) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(0..<2, id: \.self) { column in file(isFolder: (row + column) % 3 == 2) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(wallpaper)
            wallpaper
        }
        .frame(width: 112, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityHidden(true)
    }

    private var wallpaper: some View {
        LinearGradient(colors: [Color(red: 0.15, green: 0.33, blue: 0.75), Color(red: 0.38, green: 0.22, blue: 0.78)],
                       startPoint: .bottomLeading, endPoint: .topTrailing)
    }

    private func file(isFolder: Bool) -> some View {
        VStack(spacing: 2) {
            IconImage(isFolder ? "folder.fill" : "photo.fill", weight: .regular)
                .font(.system(size: 12))
                .foregroundStyle(.white)
            Capsule().fill(.white.opacity(0.6)).frame(width: 14, height: 2)
        }
        .frame(width: 18)
    }
}
