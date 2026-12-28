import SwiftUI

extension View {
    /// Esc runs `action` (closes the sheet or window this view fills), while
    /// the visible default button keeps Return. The button that carries the
    /// shortcut takes no space and is not shown or read out.
    func closesOnEscape(_ action: @escaping () -> Void) -> some View {
        background {
            Button(String(localized: .commonClose), action: action)
                .keyboardShortcut(.cancelAction)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}
