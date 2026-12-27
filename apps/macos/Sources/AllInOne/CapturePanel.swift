import AppKit

/// A panel over the screen, small and of glass unless said otherwise.
/// Borderless, so no capture shows it, but for the few marked
/// `AppearsInCaptures`; it never activates the app.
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
    /// For what stays up while recording: under the selection overlay and
    /// every panel that goes with it, over everything else.
    static let recordingLevel = NSWindow.Level(rawValue: SelectionPanel.usualLevel.rawValue - 1)

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// The size it wants for what it shows.
    var size: CGSize { frame.size }

    /// Fades away and is gone; no click reaches it meanwhile.
    func fadeOut() {
        guard isVisible else { return }
        ignoresMouseEvents = true
        Motion.animate({ animator().alphaValue = 0 }, completion: { self.orderOut(nil) })
    }

    /// Off the screen nothing in it is under the pointer: no exit comes,
    /// and it may come back somewhere else.
    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        if let contentView { ChromeButton.forgetPointer(in: contentView) }
    }

    /// Moves the panel, and redraws its shadow when its size changed.
    func place(_ frame: CGRect) {
        guard frame != self.frame else { return }
        let resized = frame.size != self.frame.size
        setFrame(frame, display: true)
        if resized { invalidateShadow() }
    }
}
