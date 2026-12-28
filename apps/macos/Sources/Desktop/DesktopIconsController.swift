import AppKit
import Combine
import ImageIO

/// What hides the desktop icons (Settings → Wallpaper).
enum DesktopCover: String, CaseIterable {
    case wallpaper, customImage, plainColor

    var title: String {
        switch self {
        case .wallpaper: return String(localized: .desktopWallpaper)
        case .customImage: return String(localized: .desktopCustomWallpaper)
        case .plainColor: return String(localized: .backgroundPlainColor)
        }
    }
}

struct DesktopDisplay: Equatable {
    let id: CGDirectDisplayID
    let frame: CGRect
    let scale: CGFloat

    @MainActor static var connected: [DesktopDisplay] {
        NSScreen.screens.compactMap { screen in
            screen.displayID.map { DesktopDisplay(id: $0, frame: screen.frame, scale: screen.backingScaleFactor) }
        }
    }
}

/// Hide Desktop Icons: a cover over every display's icons while it is on.
/// Finder and its settings are not touched, and quitting ends it.
@MainActor
final class DesktopIconsController {
    private(set) var isHidden = false
    private(set) var covers: [CGDirectDisplayID: DesktopCoverWindow] = [:]
    /// The covers being drawn, if any.
    private(set) var drawing: Task<Void, Never>?
    private let settings: AppSettings
    private let wallpaper: WallpaperProviding
    private let displays: @MainActor () -> [DesktopDisplay]
    /// The desktop picture's file, for when the wallpaper cannot be read
    /// from the screen (no permission).
    private let pictureFile: @MainActor (CGDirectDisplayID, CGFloat) throws -> CGImage
    private var observers: Set<AnyCancellable> = []

    init(settings: AppSettings, wallpaper: WallpaperProviding = SystemWallpaper(),
         displays: @escaping @MainActor () -> [DesktopDisplay] = { DesktopDisplay.connected },
         pictureFile: @escaping @MainActor (CGDirectDisplayID, CGFloat) throws -> CGImage = { try SystemWallpaper.desktopPicture(for: $0, scale: $1) },
         notifications: NotificationCenter = .default, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        self.settings = settings
        self.wallpaper = wallpaper
        self.displays = displays
        self.pictureFile = pictureFile
        notifications.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.redraw() } }
            .store(in: &observers)
        workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.settings.desktopCover != .plainColor, !self.settings.keepCoverAcrossSpaces else { return }
                    self.redraw()
                }
            }
            .store(in: &observers)
        // A published property changes just after it says so.
        Publishers.Merge4(settings.$desktopCover.dropFirst().map { _ in }, settings.$desktopCoverImage.dropFirst().map { _ in },
                          settings.$desktopCoverColor.dropFirst().map { _ in }, settings.$keepCoverAcrossSpaces.dropFirst().map { _ in })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.redraw() } }
            .store(in: &observers)
    }

    func toggle() {
        isHidden.toggle()
        redraw()
    }

    /// One cover per connected display, drawn as set. A cover already up
    /// keeps its picture until the new one is ready.
    private func redraw() {
        drawing?.cancel()
        let displays = isHidden ? displays() : []
        for (id, cover) in covers where !displays.contains(where: { $0.id == id }) {
            cover.orderOut(nil)
            covers[id] = nil
        }
        guard !displays.isEmpty else { return drawing = nil }
        for display in displays { covers[display.id]?.setFrame(display.frame, display: true) }
        drawing = Task { [weak self] in
            for display in displays {
                let picture = await self?.picture(for: display)
                guard let self, !Task.isCancelled else { return }
                self.show(picture, on: display)
            }
        }
    }

    private func show(_ picture: CGImage?, on display: DesktopDisplay) {
        let cover = covers[display.id] ?? DesktopCoverWindow()
        cover.setFrame(display.frame, display: true)
        cover.draw(color: HexColor.color(settings.desktopCoverColor) ?? .black, picture: picture)
        covers[display.id] = cover
        ScreenPresence.orderFront(cover)
    }

    /// nil for the plain colour, and when no picture can be read.
    private func picture(for display: DesktopDisplay) async -> CGImage? {
        switch settings.desktopCover {
        case .plainColor: return nil
        case .customImage:
            if let url = settings.desktopCoverImage, let image = await Self.read(url, for: display) { return image }
        case .wallpaper: break
        }
        if let image = try? await wallpaper.wallpaper(for: display.id, scale: display.scale) { return image }
        return try? pictureFile(display.id, display.scale)
    }

    /// The file, no larger than covering the display takes.
    private static func read(_ url: URL, for display: DesktopDisplay) async -> CGImage? {
        let longest = max(display.frame.width, display.frame.height) * display.scale * 2
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: longest,
            ] as CFDictionary)
        }.value
    }
}

/// Colours as "#RRGGBB" in sRGB, how the settings keep them.
enum HexColor {
    static func color(_ text: String) -> CGColor? {
        guard text.count == 7, text.hasPrefix("#"), let value = UInt32(text.dropFirst(), radix: 16) else { return nil }
        return CGColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func text(_ color: NSColor) -> String? {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}
