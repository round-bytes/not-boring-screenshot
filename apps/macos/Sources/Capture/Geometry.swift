import CoreGraphics

/// Coordinate conversions between AppKit's global space (origin at the bottom
/// left of the primary display, y up), Core Graphics' global space (origin at
/// the top left of the primary display, y down) and display-local points
/// (origin at the top left of one display, y down, which ScreenCaptureKit's
/// `sourceRect` uses).
enum Geometry {
    /// A rect in global AppKit points to points local to `screenFrame` (the
    /// display's `NSScreen.frame`), with a top-left origin.
    static func displayLocalRect(fromGlobal rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX,
               y: screenFrame.maxY - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// A rect in global Core Graphics points to global AppKit points.
    static func appKitRect(fromCG rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX,
               y: primaryScreenHeight - rect.maxY,
               width: rect.width,
               height: rect.height)
    }

    /// Point size to whole pixels, rounded, never zero.
    static func pixelSize(points: CGSize, scale: CGFloat) -> (width: Int, height: Int) {
        (max(1, Int((points.width * scale).rounded())),
         max(1, Int((points.height * scale).rounded())))
    }
}
