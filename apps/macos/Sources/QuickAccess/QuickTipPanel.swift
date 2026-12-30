import SwiftUI

/// The card over the others with a tip on it. As a card, it never activates
/// the app or takes the keyboard.
final class QuickTipPanel: NSPanel {
    let tip: QuickTip
    private let surround: CardSurroundPanel

    /// A click on a panel that is not key still presses the button.
    private final class Host: NSHostingView<QuickTipView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    init(_ tip: QuickTip, onDone: @escaping () -> Void) {
        self.tip = tip
        let host = Host(rootView: QuickTipView(tip: tip, onDone: onDone))
        let frame = CGRect(origin: .zero, size: host.fittingSize)
        surround = CardSurroundPanel(around: frame)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        host.sizingOptions = []
        contentView = host
        setContentSize(frame.size)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func present() {
        ScreenPresence.orderFront(self)
        guard isVisible, surround.parent == nil else { return }
        surround.setFrame(CardSurroundPanel.frame(around: frame), display: true)
        addChildWindow(surround, ordered: .below)
    }

    override func orderOut(_ sender: Any?) {
        if surround.parent != nil { removeChildWindow(surround) }
        surround.orderOut(nil)
        super.orderOut(sender)
    }

    func setAlpha(_ alpha: CGFloat) {
        alphaValue = alpha
        surround.alphaValue = alpha
    }

    func fade(to alpha: CGFloat) {
        animator().alphaValue = alpha
        surround.animator().alphaValue = alpha
    }
}

struct QuickTipView: View {
    let tip: QuickTip
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(String(localized: .quickTipTitle)).font(.system(size: 13, weight: .bold))
                Text(verbatim: "⚡️").font(.system(size: 13)).accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            Text(words)
                .font(.system(size: 13))
                .foregroundStyle(Color(white: 0.78))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 7)
            Button(action: onDone) {
                Text(String(localized: .quickTipDone))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(white: 0.9))
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(TipButtonStyle())
            .padding(.top, 14)
        }
        .padding(15)
        .frame(width: OverlayLayout.cardSize.width)
        .background(Color(white: 0.155))
        .clipShape(RoundedRectangle(cornerRadius: OverlayLayout.cardCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: OverlayLayout.cardCornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        }
    }

    /// The words to notice are white, the others grey.
    private var words: AttributedString {
        var text = tip.text
        for run in text.runs where run.inlinePresentationIntent == .stronglyEmphasized { text[run.range].foregroundColor = .white }
        return text
    }

    private struct TipButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(configuration.isPressed ? 0.18 : 0.1)))
        }
    }
}
