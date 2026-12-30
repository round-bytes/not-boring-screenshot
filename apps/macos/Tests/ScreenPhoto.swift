import AppKit
import XCTest
@testable import NotBoringScreenshot

/// Pictures of the app's screens for the snapshot tests: drawn into a bitmap,
/// or, with `NBS_SCREEN_PHOTOS` set, photographed on the real screen. A
/// drawing shows no live glass, no shadow and only inactive controls; for a
/// photograph every screen shows on the display for a moment.
@MainActor
enum ScreenPhoto {
    static let isOn = ProcessInfo.processInfo.environment["NBS_SCREEN_PHOTOS"] != nil

    /// How long a screen shows before its photograph, for its materials to settle.
    private static let settling: TimeInterval = 0.25

    /// A window that takes the keyboard, so that its controls look active.
    private final class Stage: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// `view`, which is in a window, as it looks now.
    static func picture(of view: NSView) throws -> NSBitmapImageRep {
        guard isOn, let window = view.window else {
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep
        }
        // A plain window only holds the view: ours stands in for it.
        guard type(of: window) == NSWindow.self, window.styleMask == .borderless, let content = window.contentView else {
            let place = window.frame, level = window.level
            defer {
                window.orderOut(nil)
                window.level = level
                window.setFrame(place, display: false)
            }
            return try photograph(view, in: window)
        }
        let stage = Stage(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        stage.isReleasedWhenClosed = false
        stage.appearance = window.appearance
        stage.isOpaque = false
        stage.backgroundColor = .clear
        stage.hasShadow = false
        window.contentView = nil
        stage.contentView = content
        defer {
            stage.contentView = nil
            window.contentView = content
            stage.close()
        }
        return try photograph(view, in: stage)
    }

    /// `panel` with the panels that stand on it.
    static func picture(of panel: NSWindow, with others: [NSWindow]) throws -> NSBitmapImageRep {
        let backdrop = backdrop(panel.frame.insetBy(dx: -20, dy: -20), appearance: panel.effectiveAppearance)
        let windows = [backdrop, panel] + others
        others.forEach { $0.alphaValue = 1 }
        defer { windows.forEach { $0.orderOut(nil) } }
        show(windows)
        return try photograph(windows, in: panel.frame)
    }

    private static func photograph(_ view: NSView, in window: NSWindow) throws -> NSBitmapImageRep {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        window.setFrameOrigin(CGPoint(x: (screen.midX - window.frame.width / 2).rounded(), y: (screen.midY - window.frame.height / 2).rounded()))
        let place = window.convertToScreen(view.convert(view.bounds, to: nil))
        let backdrop = backdrop(place.insetBy(dx: -20, dy: -20), appearance: window.effectiveAppearance)
        defer { backdrop.close() }
        show([backdrop, window])
        return try photograph([backdrop, window], in: place)
    }

    /// `views`, back to front, each its own window, where their frames say.
    static func picture(of views: [NSView], size: NSSize, appearance: NSAppearance.Name, inWindow: (() -> Void)?) throws -> NSBitmapImageRep {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let corner = CGPoint(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded())
        let windows = views.map { view -> NSWindow in
            let window = Stage(contentRect: view.frame.offsetBy(dx: corner.x, dy: corner.y), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.appearance = NSAppearance(named: appearance)
            window.contentView = view
            return window
        }
        defer {
            for window in windows {
                window.contentView = nil
                window.close()
            }
        }
        show(windows, prepare: inWindow)
        return try photograph(windows, in: CGRect(origin: corner, size: size))
    }

    private static func backdrop(_ frame: CGRect, appearance: NSAppearance) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua, view = NSView(), gradient = CAGradientLayer()
        gradient.colors = isDark
            ? [NSColor(srgbRed: 0.36, green: 0.5, blue: 0.68, alpha: 1).cgColor, NSColor(srgbRed: 0.33, green: 0.42, blue: 0.2, alpha: 1).cgColor]
            : [NSColor(srgbRed: 0.8, green: 0.88, blue: 0.96, alpha: 1).cgColor, NSColor(srgbRed: 0.86, green: 0.9, blue: 0.8, alpha: 1).cgColor]
        view.layer = gradient
        view.wantsLayer = true
        window.contentView = view
        return window
    }

    private static func show(_ windows: [NSWindow], prepare: (() -> Void)? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        for window in windows {
            window.level = .floating
            window.orderFrontRegardless()
        }
        windows.last?.makeKey()
        prepare?()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: settling))
    }

    /// `windows` of this app within `area` of the screen, and nothing else
    /// that is on it, so no permission is asked for.
    static func photograph(_ windows: [NSWindow], in area: CGRect) throws -> NSBitmapImageRep {
        let top = try XCTUnwrap(NSScreen.screens.first).frame.maxY
        let bounds = CGRect(x: area.minX, y: top - area.maxY, width: area.width, height: area.height)
        let image = try XCTUnwrap(photograph(windows.reversed().map { CGWindowID($0.windowNumber) }, in: bounds), "no photograph")
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = area.size
        return rep
    }

    static func photograph(_ windows: [CGWindowID], in bounds: CGRect) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
        var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let list = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        return unsafeBitCast(symbol, to: Capture.self)(bounds, list, 0)?.takeRetainedValue()
    }
}
