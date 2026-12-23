import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Still capture with ScreenCaptureKit (`SCScreenshotManager`, macOS 14+).
/// Every capture builds its filter from fresh shareable content and leaves
/// out this app's capture chrome, so the selection overlay and thumbnails
/// never appear in it. The app's real windows (`CaptureVisibility`) stay.
final class SCKScreenCapturer: ScreenCapturer {
    static let ownBundleID = Bundle.main.bundleIdentifier ?? "com.roundbytes.notboringscreenshot"
    /// Read for every capture of a display.
    private let hidesDesktopIcons: @MainActor () -> Bool

    init(hidesDesktopIcons: @escaping @MainActor () -> Bool = { false }) {
        self.hidesDesktopIcons = hidesDesktopIcons
    }

    func captureRect(_ rect: CGRect, displayID: CGDirectDisplayID, showsCursor: Bool) async throws -> CapturedImage {
        try await capture { [self] in
            let content = try await shareableContent()
            let filter = try await displayFilter(displayID, content: content)
            let scale = CGFloat(filter.pointPixelScale)
            let config = SCStreamConfiguration()
            config.sourceRect = rect
            let pixels = Geometry.pixelSize(points: rect.size, scale: scale)
            config.width = pixels.width
            config.height = pixels.height
            config.captureResolution = .best
            config.showsCursor = showsCursor
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return CapturedImage(image: image, scale: scale)
        }
    }

    func captureDisplay(_ displayID: CGDirectDisplayID, showsCursor: Bool) async throws -> CapturedImage {
        try await capture { [self] in
            let content = try await shareableContent()
            let filter = try await displayFilter(displayID, content: content)
            let scale = CGFloat(filter.pointPixelScale)
            let config = SCStreamConfiguration()
            let pixels = Geometry.pixelSize(points: filter.contentRect.size, scale: scale)
            config.width = pixels.width
            config.height = pixels.height
            config.captureResolution = .best
            config.showsCursor = showsCursor
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return CapturedImage(image: image, scale: scale)
        }
    }

    func captureWindow(_ windowID: CGWindowID, includeShadow: Bool) async throws -> CapturedImage {
        try await capture {
            let content = try await self.shareableContent()
            guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
                throw CaptureError.windowNotFound
            }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            let config = SCStreamConfiguration()
            let pixels = Geometry.pixelSize(points: filter.contentRect.size, scale: scale)
            config.width = pixels.width
            config.height = pixels.height
            config.captureResolution = .best
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = !includeShadow
            config.shouldBeOpaque = false
            config.backgroundColor = CGColor.clear
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            return CapturedImage(image: image, scale: scale)
        }
    }

    func windows() async throws -> [WindowInfo] {
        try await capture { [self] in
            let content = try await shareableContent()
            // ScreenCaptureKit does not promise an order; the window server's
            // on-screen list is front to back.
            let order = Self.frontToBackOrder()
            let primaryHeight = CGDisplayBounds(CGMainDisplayID()).height
            let kept = await keptOwnWindowIDs()
            return content.windows
                .filter { window in
                    window.isOnScreen
                        && window.windowLayer == 0
                        && !window.frame.isEmpty
                        && (window.owningApplication?.bundleIdentifier != Self.ownBundleID || kept.contains(window.windowID))
                }
                .sorted { (order[$0.windowID] ?? .max) < (order[$1.windowID] ?? .max) }
                .map { window in
                    WindowInfo(id: window.windowID,
                               frame: Geometry.appKitRect(fromCG: window.frame, primaryScreenHeight: primaryHeight),
                               appName: window.owningApplication?.applicationName ?? "",
                               title: window.title ?? "")
                }
        }
    }

    // MARK: Helpers

    private func shareableContent() async throws -> SCShareableContent {
        try await Self.shareableContent()
    }

    static func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    private func displayFilter(_ displayID: CGDirectDisplayID, content: SCShareableContent) async throws -> SCContentFilter {
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayNotFound
        }
        let left = CaptureExclusions(windows: Self.listed(content), ownApp: Self.ownBundleID, keptOwn: await keptOwnWindowIDs(),
                                     hidesDesktopIcons: await hidesDesktopIcons())
        return Self.filter(display, leavingOut: left, content: content)
    }

    static func listed(_ content: SCShareableContent) -> [ListedWindow] {
        content.windows.map { ListedWindow(id: $0.windowID, owner: $0.owningApplication?.bundleIdentifier, layer: $0.windowLayer) }
    }

    static func filter(_ display: SCDisplay, leavingOut left: CaptureExclusions, content: SCShareableContent) -> SCContentFilter {
        SCContentFilter(display: display, excludingApplications: content.applications.filter { left.apps.contains($0.bundleIdentifier) },
                        exceptingWindows: content.windows.filter { left.except.contains($0.windowID) })
    }

    private func keptOwnWindowIDs() async -> Set<CGWindowID> { await Self.keptOwnWindowIDs() }

    static func keptOwnWindowIDs() async -> Set<CGWindowID> {
        await MainActor.run { CaptureVisibility.capturedWindowIDs(among: NSApp.windows) }
    }

    private static func frontToBackOrder() -> [CGWindowID: Int] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var order: [CGWindowID: Int] = [:]
        for (index, info) in list.enumerated() {
            if let number = info[kCGWindowNumber as String] as? NSNumber {
                order[CGWindowID(number.uint32Value)] = index
            }
        }
        return order
    }

    /// Checks the permission first (so no ScreenCaptureKit call is made
    /// without it) and maps errors to `CaptureError`.
    private func capture<T>(_ body: () async throws -> T) async throws -> T { try await Self.withPermission(body) }

    static func withPermission<T>(_ body: () async throws -> T) async throws -> T {
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permissionDenied }
        do {
            return try await body()
        } catch let error as CaptureError {
            throw error
        } catch let error as NSError where error.domain == SCStreamErrorDomain && error.code == SCStreamError.Code.userDeclined.rawValue {
            throw CaptureError.permissionDenied
        } catch {
            if !CGPreflightScreenCaptureAccess() { throw CaptureError.permissionDenied }
            throw CaptureError.failed(error.localizedDescription)
        }
    }
}
