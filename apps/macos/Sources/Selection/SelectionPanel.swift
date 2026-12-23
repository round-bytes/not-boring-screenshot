import AppKit

/// A borderless, non-activating panel covering one screen above everything,
/// including full-screen apps.
final class SelectionPanel: NSPanel {
    let screenRef: NSScreen
    let selectionView: SelectionView
    /// The display's picture under it, while the screen is frozen.
    let frozenView: FrozenView

    @MainActor
    init(screen: NSScreen, controller: SelectionOverlayController) {
        screenRef = screen
        selectionView = SelectionView(screen: screen, controller: controller)
        frozenView = FrozenView(frame: CGRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = Self.usualLevel
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isMovable = false
        acceptsMouseMovedEvents = true
        // Said outright, so the system never decides by the pixel: a click
        // inside a selection is the overlay's.
        ignoresMouseEvents = false
        animationBehavior = .none
        let content = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        for view in [frozenView, selectionView] as [NSView] {
            view.frame = content.bounds
            view.autoresizingMask = [.width, .height]
            content.addSubview(view)
        }
        contentView = content
        setFrame(screen.frame, display: false)
    }

    static let usualLevel = NSWindow.Level.screenSaver

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func syncFrameToScreen() {
        if frame != screenRef.frame {
            setFrame(screenRef.frame, display: false)
        }
    }
}
