import AppKit

/// One floating thumbnail. Never activates the app; it takes the keyboard
/// only after a click, so typing in the frontmost app is never interrupted.
final class QuickAccessPanel: NSPanel {
    let thumbnail: ThumbnailView
    /// Under the card: its shadow and the newest one's outline.
    let surround: CardSurroundPanel

    init(thumbnail: ThumbnailView, frame: CGRect) {
        self.thumbnail = thumbnail
        surround = CardSurroundPanel(around: frame)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        // The system's own shadow is too small: see `surround`.
        hasShadow = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        // The app is a menu bar agent and rarely active; without this no
        // tooltip on a card would ever show.
        allowsToolTipsWhenApplicationIsInactive = true
        animationBehavior = .none
        contentView = thumbnail
    }

    /// Shows the card without making it key. The surround goes with the card
    /// wherever it moves, as its child.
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

    /// The card with what lies around it; a child does not fade with its
    /// parent by itself. Inside `Motion.animate` it goes there over time.
    func fade(to alpha: CGFloat, surround surroundAlpha: CGFloat? = nil) {
        animator().alphaValue = alpha
        surround.animator().alphaValue = surroundAlpha ?? alpha
    }

    func setAlpha(_ alpha: CGFloat) {
        alphaValue = alpha
        surround.alphaValue = alpha
    }

    /// The outline that tells the newest card from the others; it goes by
    /// itself.
    func showNewestOutline() {
        for layer in [thumbnail.outline, surround.outline] {
            Motion.animate(layer, at: .newestOutline, from: ["opacity": OverlayLayout.outlineOpacity, "borderWidth": 2 * OverlayLayout.outlineReach])
        }
    }

    func endNewestOutline() {
        for layer in [thumbnail.outline, surround.outline] { layer.removeAllAnimations() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The app that had the keyboard before a click gave it to this panel.
    private var previousApp: NSRunningApplication?

    /// Whether the keyboard came from a click on this card. Esc closes a
    /// card only then: a card that is merely handed key status (a pin that
    /// had the keyboard closed) must not close on the next Esc.
    private(set) var hasKeyboardFromClick = false

    override func resignKey() {
        super.resignKey()
        hasKeyboardFromClick = false
    }

    /// Takes the keyboard after a click, remembering who had it.
    func takeKeyboard() {
        hasKeyboardFromClick = true
        if !isKeyWindow {
            let front = NSWorkspace.shared.frontmostApplication
            previousApp = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        }
        makeKey()
    }

    /// Gives the keyboard back without closing. A non-activating panel takes
    /// key status without activating the app, so ordering it out drops key
    /// status and the window server returns key focus to the active app;
    /// ordering it straight back in keeps it on screen without making it key.
    func releaseKeyboard() {
        guard isKeyWindow else { return }
        let previous = previousApp
        previousApp = nil
        orderOut(nil)
        present()
        // If the app did become active (it should not), hand activation back.
        if NSApp.isActive, let previous, !previous.isTerminated {
            NSApp.yieldActivation(to: previous)
            previous.activate(from: NSRunningApplication.current, options: [])
        }
    }
}
