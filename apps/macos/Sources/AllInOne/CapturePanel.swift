import AppKit

/// A panel over the screen, small and of glass unless said otherwise.
/// Borderless and never marked `AppearsInCaptures`, so no capture shows it;
/// it never activates the app.
class CapturePanel: NSPanel {
    init(content: NSView, cornerRadius: CGFloat = ChromeDrawing.capturePanelCornerRadius, glass: Bool = true) {
        super.init(contentRect: CGRect(origin: .zero, size: content.frame.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        becomesKeyOnlyIfNeeded = true
        level = Self.usualLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = glass
        isMovable = false
        animationBehavior = .none
        contentView = glass ? Glass.panel(cornerRadius: cornerRadius, content: content) : content
    }

    /// Just above the selection overlay.
    static let usualLevel = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Moves the panel, and redraws its shadow when its size changed.
    func place(_ frame: CGRect) {
        guard frame != self.frame else { return }
        let resized = frame.size != self.frame.size
        setFrame(frame, display: true)
        if resized { invalidateShadow() }
    }
}
