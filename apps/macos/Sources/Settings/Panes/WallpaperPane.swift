import SwiftUI

struct WallpaperPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Pane(labelEdge: Self.edge) {
            DesktopCoverChoices(settings: settings)
                .padding(.leading, Self.leading)
            PaneLine(space: 14)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: .settingsWallpaperWindowScreenshots))
                    PaneNote(String(localized: .settingsWallpaperTransparentNote), width: 175)
                }
                .padding(.top, 8)
                .frame(width: 210, alignment: .leading)
                ForEach(WindowBackground.allCases, id: \.self) { choice in
                    BackgroundChoice(choice: choice, isSelected: settings.windowBackground == choice) {
                        settings.windowBackground = choice
                    }
                }
            }
            .padding(.leading, Self.leading)
            .padding(.bottom, 38)
            PaneRow(String(localized: .settingsWallpaperPaddingLabel)) {
                PaneSlider(String(localized: .settingsWallpaperPadding), value: $settings.windowPaddingStop, in: 0...6, step: 1,
                           captions: [String(localized: .commonMin), "", String(localized: .commonDefaultValue), "", "", "", String(localized: .commonMax)], width: 340)
                    .disabled(settings.windowBackground != .wallpaper)
            }
            PaneRow(String(localized: .settingsShadowLabel)) {
                Toggle(String(localized: .settingsWallpaperCaptureShadow), isOn: $settings.windowShadow)
                PaneNote(String(localized: .settingsWallpaperShadowNote), width: 380)
            }
            .padding(.bottom, 20)
        }
    }

    /// This tab's rows start at the left of a column in the middle.
    static let leading: CGFloat = 130
    private static let edge: CGFloat = 184
}

/// The three covers as radio buttons, each with its own control.
private struct DesktopCoverChoices: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(String(localized: .settingsWallpaperHiddenIconsNote))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.bottom, 22)
            radio(.wallpaper)
            Toggle(String(localized: .settingsWallpaperKeepAcrossSpaces), isOn: $settings.keepCoverAcrossSpaces)
                .padding(.leading, 20)
                .padding(.top, 13)
                .disabled(settings.desktopCover != .wallpaper)
            HStack(spacing: 9) {
                radio(.customImage)
                CoverImagePopUp(settings: settings)
                    .controlSize(.large)
                    .disabled(settings.desktopCover != .customImage)
            }
            .padding(.top, 24)
            HStack(spacing: 9) {
                radio(.plainColor)
                HexColorWell(hex: $settings.desktopCoverColor, fallback: "#000000")
                    .disabled(settings.desktopCover != .plainColor)
            }
            .padding(.top, 20)
        }
    }

    /// One button of the group: a picker with this choice alone, so that
    /// other controls can stand between the buttons.
    private func radio(_ choice: DesktopCover) -> some View {
        Picker("", selection: $settings.desktopCover) {
            Text(choice == .wallpaper ? choice.title : String(localized: .settingsWallpaperChoice(name: choice.title))).tag(choice)
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        .fixedSize()
    }
}

/// The chosen picture's name, and Choose… for another.
private struct CoverImagePopUp: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        PanePopUp(selection: Binding<URL?>(get: { settings.desktopCoverImage }, set: { if let url = $0 { settings.desktopCoverImage = url } }),
                  options: (settings.desktopCoverImage.map { [($0.lastPathComponent, Optional($0))] } ?? []) + [(String(localized: .settingsChooseEllipsis), nil)], width: 268,
                  onPick: { if $0 == nil { choose() } })
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = String(localized: .commonChoose)
        panel.directoryURL = settings.desktopCoverImage?.deletingLastPathComponent()
        ScreenPresence.activateApp()
        if panel.runModal() == .OK, let url = panel.url { settings.desktopCoverImage = url }
    }
}

/// One of the two window-background choices: a small drawing of a window and
/// its name, ringed in the accent colour when chosen.
private struct BackgroundChoice: View {
    let choice: WindowBackground
    let isSelected: Bool
    let action: () -> Void

    static let size = CGSize(width: 74, height: 56)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                ZStack {
                    backdrop
                    // A window: its three buttons in a strip over a body.
                    VStack(spacing: 0) {
                        HStack(spacing: 2.5) {
                            ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 4, height: 4) }
                            Spacer()
                        }
                        .padding(.leading, 4)
                        .frame(height: 9)
                        .background(Color(white: 0.9))
                        Rectangle().fill(Color.white)
                    }
                    .frame(width: 48, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.18)))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                        .padding(-3)
                )
                Text(choice.title)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(width: 111)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var backdrop: some View {
        switch choice {
        case .wallpaper:
            LinearGradient(colors: [Color(red: 0.98, green: 0.62, blue: 0.40), Color(red: 0.55, green: 0.36, blue: 0.85)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .transparent:
            Checkerboard()
        }
    }
}

/// Light grey squares, the usual sign for transparency.
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 8
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int(ceil(size.height / cell)) {
                for column in 0..<Int(ceil(size.width / cell)) where (row + column).isMultiple(of: 2) {
                    let r = CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    context.fill(Path(r), with: .color(Color(white: 0.85)))
                }
            }
        }
    }
}
