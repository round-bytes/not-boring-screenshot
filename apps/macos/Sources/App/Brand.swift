import AppKit

/// The app's colours, defined once.
enum Brand {
    /// Azure, #1E88FF.
    static let accent = NSColor(srgbRed: 0x1E / 255, green: 0x88 / 255, blue: 0xFF / 255, alpha: 1)
    /// Cyan, #5AD7FF, the gradient partner of `accent`.
    static let accentPartner = NSColor(srgbRed: 0x5A / 255, green: 0xD7 / 255, blue: 0xFF / 255, alpha: 1)
}
