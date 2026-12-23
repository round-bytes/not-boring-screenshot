import SwiftUI

struct WallpaperPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Pane {
            PaneRow("Window screenshots:") {
                HStack(spacing: 16) {
                    ForEach(WindowBackground.allCases, id: \.self) { choice in
                        BackgroundChoice(choice: choice, isSelected: settings.windowBackground == choice) {
                            settings.windowBackground = choice
                        }
                    }
                }
                // The row's label lines up with the top of the pictures, not
                // with their names underneath.
                .alignmentGuide(.firstTextBaseline) { d in d[.top] + 13 }
                PaneNote("Hold Shift as you click a window to capture it transparent this once.")
            }
            if settings.windowBackground == .wallpaper {
                PaneRow("Padding:") {
                    VStack(spacing: 2) {
                        Slider(value: $settings.windowPadding, in: 0...1)
                            .labelsHidden()
                        HStack {
                            Text("Min")
                            Spacer()
                            Text("Default")
                            Spacer()
                            Text("Max")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .frame(width: paneControlWidth)
                }
            }
            PaneGap()
            PaneRow("Shadow:") {
                Toggle("Capture window shadow", isOn: $settings.windowShadow)
                PaneNote("Hold Option as you click a window to leave its shadow out this once.")
            }
        }
    }
}

/// One of the two window-background choices: a small drawing of ours and
/// its name, ringed in the accent colour when chosen.
private struct BackgroundChoice: View {
    let choice: WindowBackground
    let isSelected: Bool
    let action: () -> Void

    static let size = CGSize(width: 112, height: 72)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    backdrop
                    // A window outline: a title bar strip over a body.
                    VStack(spacing: 0) {
                        Rectangle().fill(Color(white: 0.86)).frame(height: 9)
                        Rectangle().fill(Color.white)
                    }
                    .frame(width: 64, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.18)))
                    .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 3)
                        .padding(-3)
                )
                Text(choice.title)
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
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
