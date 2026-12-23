import CoreGraphics

/// Takes still captures. The real implementation uses ScreenCaptureKit; tests
/// use a fake.
protocol ScreenCapturer {
    /// `rect` is in display-local points with a top-left origin.
    func captureRect(_ rect: CGRect, displayID: CGDirectDisplayID, showsCursor: Bool) async throws -> CapturedImage
    func captureDisplay(_ displayID: CGDirectDisplayID, showsCursor: Bool) async throws -> CapturedImage
    func captureWindow(_ windowID: CGWindowID, includeShadow: Bool) async throws -> CapturedImage
    /// On-screen, layer-0 windows ordered front to back, this app's own excluded.
    func windows() async throws -> [WindowInfo]
}
