import KeyboardShortcuts
import SwiftUI

struct ReadyStep: View {
    @ObservedObject var model: OnboardingModel

    var body: some View {
        GuidePage(title: String(localized: .onboardingReadyTitle), message: String(localized: .onboardingReadyMessage),
                  top: 42, gap: 14) {
            IconImage("checkmark.circle", weight: .medium)
                .font(.system(size: 20))
                .foregroundStyle(.green)
                .accessibilityHidden(true)
        } extra: {
            MenuBarPicture(model: model)
                .padding(.top, 36)
        }
    }
}

/// The menu bar with the app's menu open, drawn from the menu itself and the
/// keys the user has now.
private struct MenuBarPicture: View {
    @ObservedObject var model: OnboardingModel

    private static let rows: [StatusMenuEntry.Item] = StatusMenuLayout.entries.prefix(7).compactMap {
        if case .item(let item) = $0 { item } else { nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Spacer()
                Image("MenuBarIcon")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 15, height: 15)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.15)))
                ForEach(["wifi", "battery.75percent", "magnifyingglass", "switch.2"], id: \.self) { symbol in
                    IconImage(symbol, weight: .regular).font(.system(size: 12)).opacity(0.45)
                }
            }
            .foregroundStyle(.black)
            .padding(.trailing, 16)
            .frame(height: 26)
            .background(.white.opacity(0.35))
            menu
        }
        .frame(width: 400, height: 200, alignment: .top)
        .background(LinearGradient(colors: [Color(red: 0.55, green: 0.73, blue: 0.86), Color(red: 0.75, green: 0.89, blue: 0.92)],
                                   startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityHidden(true)
    }

    private var menu: some View {
        VStack(spacing: 0) {
            ForEach(Array(Self.rows.enumerated()), id: \.offset) { _, item in
                row(item, isHighlighted: item.shortcut == .captureArea)
            }
        }
        .padding(4)
        .frame(width: 236)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(red: 0.26, green: 0.40, blue: 0.48)))
        .foregroundStyle(.white)
    }

    private func row(_ item: StatusMenuEntry.Item, isHighlighted: Bool) -> some View {
        HStack(spacing: 8) {
            IconImage(item.symbol ?? "", weight: .regular).frame(width: 18)
            Text(item.title).lineLimit(1)
            Spacer(minLength: 8)
            if let name = item.shortcut, let key = model.shortcutText(for: name) {
                Text(key).opacity(0.6)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 7)
        .frame(height: 23)
        .background(RoundedRectangle(cornerRadius: 5).fill(isHighlighted ? Color.accentColor : Color.clear))
    }
}
