import AppKit
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import os

/// The desktop picture of one display, without icons or windows.
protocol WallpaperProviding {
    /// The whole display's wallpaper at `scale` pixels per point.
    func wallpaper(for display: CGDirectDisplayID, scale: CGFloat) async throws -> CGImage
    /// The desktop picture's file for `screen`, as the system names it
    /// (`NSWorkspace.desktopImageURL(for:)`); nil when there is none. The
    /// Background panel's Wallpapers section reads only this.
    @MainActor func desktopImageURL(for screen: NSScreen?) -> URL?
}

extension WallpaperProviding {
    @MainActor func desktopImageURL(for screen: NSScreen?) -> URL? { nil }
}

/// Puts a window capture on a piece of the wallpaper (Settings → Wallpaper).
enum WindowBackdrop {
    /// The window image centred on `wallpaper` (already cropped to the piece
    /// behind the window), with `padding` points on every side. The
    /// wallpaper fills the result, cropped from its centre if its shape
    /// differs.
    static func compose(window: CGImage, wallpaper: CGImage, padding: CGFloat, scale: CGFloat) -> CGImage {
        let inset = max(0, (padding * scale).rounded())
        let width = window.width + Int(inset) * 2, height = window.height + Int(inset) * 2
        let space = CapturePostProcessor.drawableSpace(window.colorSpace)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return window }
        ctx.interpolationQuality = .high
        ctx.draw(wallpaper, in: aspectFill(CGSize(width: wallpaper.width, height: wallpaper.height),
                                           in: CGRect(x: 0, y: 0, width: width, height: height)))
        ctx.draw(window, in: CGRect(x: inset, y: inset, width: CGFloat(window.width), height: CGFloat(window.height)))
        return ctx.makeImage() ?? window
    }

    /// The piece of the display behind a window, in display-local points
    /// (top-left origin): `size` centred on `windowFrame`, moved inside the
    /// display, and no larger than it.
    static func cropRect(around windowFrame: CGRect, size: CGSize, displaySize: CGSize) -> CGRect {
        let w = min(size.width, displaySize.width), h = min(size.height, displaySize.height)
        var x = windowFrame.midX - w / 2, y = windowFrame.midY - h / 2
        x = min(max(x, 0), displaySize.width - w)
        y = min(max(y, 0), displaySize.height - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// `rect` (display-local points, top-left origin) cut from a whole-display
    /// wallpaper `displaySize` points across.
    static func crop(_ wallpaper: CGImage, to rect: CGRect, displaySize: CGSize) -> CGImage {
        guard displaySize.width > 0, displaySize.height > 0 else { return wallpaper }
        let sx = CGFloat(wallpaper.width) / displaySize.width, sy = CGFloat(wallpaper.height) / displaySize.height
        let pixels = CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy).integral
        return wallpaper.cropping(to: pixels) ?? wallpaper
    }

    private static func aspectFill(_ size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let k = max(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * k, h = size.height * k
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
}

/// The wallpaper through ScreenCaptureKit: a capture of the display with a
/// filter that includes only the system's wallpaper window, so desktop
/// icons and every other window are left out. The wallpaper window belongs
/// to the Dock, sits below the desktop-icon level, covers its display
/// exactly and is titled "Wallpaper-…". When no such window is found, the
/// display's desktop picture file is drawn the way the system draws it.
struct SystemWallpaper: WallpaperProviding {
    private static let log = Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "wallpaper")

    @MainActor func desktopImageURL(for screen: NSScreen?) -> URL? {
        guard let screen = screen ?? NSScreen.main else { return nil }
        return NSWorkspace.shared.desktopImageURL(for: screen)
    }

    func wallpaper(for displayID: CGDirectDisplayID, scale: CGFloat) async throws -> CGImage {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permissionDenied }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else { throw CaptureError.displayNotFound }
        if let window = Self.wallpaperWindow(in: content.windows, displayFrame: display.frame) {
            let filter = SCContentFilter(display: display, including: [window])
            let config = SCStreamConfiguration()
            let pixels = Geometry.pixelSize(points: display.frame.size, scale: scale)
            config.width = pixels.width
            config.height = pixels.height
            config.captureResolution = .best
            config.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        Self.log.info("no wallpaper window for display \(displayID); drawing the desktop picture file")
        return try await MainActor.run { try Self.desktopPicture(for: displayID, scale: scale) }
    }

    /// The Dock's wallpaper window for the display whose frame (global Core
    /// Graphics points) is `displayFrame`.
    static func wallpaperWindow(in windows: [SCWindow], displayFrame: CGRect) -> SCWindow? {
        let iconLevel = Int(CGWindowLevelForKey(.desktopIconWindow))
        let candidates = windows.filter { window in
            window.owningApplication?.bundleIdentifier == "com.apple.dock"
                && window.windowLayer < iconLevel
                && abs(window.frame.minX - displayFrame.minX) < 1 && abs(window.frame.minY - displayFrame.minY) < 1
                && abs(window.frame.width - displayFrame.width) < 1 && abs(window.frame.height - displayFrame.height) < 1
        }
        return candidates.first { $0.title?.hasPrefix("Wallpaper") == true } ?? (candidates.count == 1 ? candidates[0] : nil)
    }

    /// The desktop picture file, scaled as the display's desktop options say.
    @MainActor
    static func desktopPicture(for displayID: CGDirectDisplayID, scale: CGFloat) throws -> CGImage {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == displayID }),
              let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw CaptureError.failed("The desktop picture could not be read.")
        }
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let size = Geometry.pixelSize(points: screen.frame.size, scale: scale)
        guard let ctx = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CapturePostProcessor.sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CaptureError.failed("The desktop picture could not be drawn.")
        }
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        let fill = (options[.fillColor] as? NSColor)?.usingColorSpace(.sRGB)?.cgColor ?? CGColor(gray: 0, alpha: 1)
        ctx.setFillColor(fill)
        ctx.fill(bounds)
        ctx.interpolationQuality = .high
        let imageSize = CGSize(width: picture.width, height: picture.height)
        let scaling = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) } ?? .scaleProportionallyUpOrDown
        let clips = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        ctx.draw(picture, in: placement(of: imageSize, in: bounds, scaling: scaling, clips: clips))
        guard let image = ctx.makeImage() else { throw CaptureError.failed("The desktop picture could not be drawn.") }
        return image
    }

    static func placement(of size: CGSize, in bounds: CGRect, scaling: NSImageScaling, clips: Bool) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let k: CGFloat
        switch scaling {
        case .scaleAxesIndependently: return bounds
        case .scaleNone: k = 1
        case .scaleProportionallyDown:
            k = min(1, min(bounds.width / size.width, bounds.height / size.height))
        default:
            k = clips ? max(bounds.width / size.width, bounds.height / size.height)
                      : min(bounds.width / size.width, bounds.height / size.height)
        }
        let w = size.width * k, h = size.height * k
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }
}
