import AppKit

/// Covers one display's desktop icons with a picture or a colour. Clicks go
/// through it, and it lies under every ordinary window.
///
/// It appears in captures: a capture shows the desktop as it looks.
@MainActor
final class DesktopCoverWindow: NSWindow, AppearsInCaptures {
    private let surface = CALayer()
    private(set) var color: CGColor?
    private(set) var picture: CGImage?

    init() {
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        canHide = false
        hasShadow = false
        animationBehavior = .none
        let view = NSView()
        view.wantsLayer = true
        contentView = view
        surface.contentsGravity = .resizeAspectFill
        surface.masksToBounds = true
        surface.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        surface.frame = view.bounds
        view.layer?.addSublayer(surface)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `picture` fills the window, over `color`.
    func draw(color: CGColor, picture: CGImage?) {
        self.color = color
        self.picture = picture
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        surface.backgroundColor = color
        surface.contents = picture
        CATransaction.commit()
    }
}
