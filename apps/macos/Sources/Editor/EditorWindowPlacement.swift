import AppKit

/// Where an editor window opens. Its size never depends on the capture: a
/// tiny capture and a 6K one open in the same window, the capture shown at
/// fit zoom inside it.
struct EditorWindowPlacement {
    /// The content size of a first editor, in points.
    static let defaultContentSize = NSSize(width: 1100, height: 720)
    /// How much of the screen's visible frame a default window may take.
    static let screenShare: CGFloat = 0.85
    /// A second editor opens this far down and to the right of the newest
    /// open one.
    static let cascadeOffset: CGFloat = 24

    /// The visible frames of the screens, the one under the pointer first.
    var screens: [NSRect]
    /// The frame the user last left an editor at, if any.
    var stored: NSRect?
    /// The frame of the newest editor still open, if any.
    var newestOpenEditor: NSRect?

    /// The screens as they are now, the one under the pointer first.
    static func currentScreens() -> [NSRect] {
        let pointer = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let under = screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        let ordered = (under.map { [$0] } ?? []) + screens.filter { $0 !== under }
        let frames = ordered.map(\.visibleFrame)
        return frames.isEmpty ? [NSRect(x: 0, y: 0, width: 1440, height: 875)] : frames
    }

    /// The window frame for a new editor whose frame is `chrome` larger than
    /// its content (title bar and toolbar) and may not be smaller than
    /// `minimum`.
    func frame(chrome: NSSize, minimum: NSSize) -> NSRect {
        let base = validStored(minimum: minimum) ?? defaultFrame(chrome: chrome, minimum: minimum)
        guard let newest = newestOpenEditor else { return base }
        // Down and to the right of the newest editor, at the usual size.
        let cascaded = NSRect(x: newest.minX + Self.cascadeOffset,
                              y: newest.maxY - Self.cascadeOffset - base.height,
                              width: base.width, height: base.height)
        guard let screen = screen(containing: cascaded) ?? screen(containing: newest) else { return base }
        return Self.clamp(cascaded, into: screen)
    }

    /// The default size, capped to the screen under the pointer and centred
    /// on it.
    func defaultFrame(chrome: NSSize, minimum: NSSize) -> NSRect {
        let visible = screens.first ?? NSRect(x: 0, y: 0, width: 1440, height: 875)
        let full = NSSize(width: Self.defaultContentSize.width + chrome.width, height: Self.defaultContentSize.height + chrome.height)
        let width = max(min(full.width, (visible.width * Self.screenShare).rounded(.down)), minimum.width)
        let height = max(min(full.height, (visible.height * Self.screenShare).rounded(.down)), minimum.height)
        return NSRect(x: (visible.midX - width / 2).rounded(), y: (visible.midY - height / 2).rounded(),
                      width: width, height: height)
    }

    /// The stored frame, while its centre is on a screen and it fits that
    /// screen's visible frame; pulled fully onto that screen.
    func validStored(minimum: NSSize) -> NSRect? {
        guard let stored, stored.width >= minimum.width, stored.height >= minimum.height,
              let screen = screens.first(where: { $0.contains(NSPoint(x: stored.midX, y: stored.midY)) }),
              stored.width <= screen.width, stored.height <= screen.height else { return nil }
        return Self.clamp(stored, into: screen)
    }

    private func screen(containing frame: NSRect) -> NSRect? {
        screens.first { $0.contains(NSPoint(x: frame.midX, y: frame.midY)) }
    }

    /// Moves `frame` (never resizing it beyond the screen) so all of it is
    /// inside `screen`.
    static func clamp(_ frame: NSRect, into screen: NSRect) -> NSRect {
        var f = frame
        f.size.width = min(f.width, screen.width)
        f.size.height = min(f.height, screen.height)
        f.origin.x = min(max(f.minX, screen.minX), screen.maxX - f.width)
        f.origin.y = min(max(f.minY, screen.minY), screen.maxY - f.height)
        return f
    }
}
