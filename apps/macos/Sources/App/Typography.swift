import AppKit

/// The app's type sizes. Views take their fonts from here, not from
/// literal sizes, so a change is made once.
enum Typography {
    /// Text in the editor's toolbar and bottom bar: one point above the
    /// system's regular control text (13).
    static let toolbarSize: CGFloat = NSFont.systemFontSize + 1
    /// Secondary text in the same bars (image size, hints): one point above
    /// the system's small size (11).
    static let toolbarSecondarySize: CGFloat = NSFont.smallSystemFontSize + 1
    /// Labels on the buttons of a quick-access card: one point under the
    /// system's regular control text (13).
    static let cardSize: CGFloat = NSFont.systemFontSize - 1

    static let toolbar = NSFont.systemFont(ofSize: toolbarSize)
    static let toolbarEmphasized = NSFont.systemFont(ofSize: toolbarSize, weight: .medium)
    static let toolbarSecondary = NSFont.systemFont(ofSize: toolbarSecondarySize)
    static let toolbarDigits = NSFont.monospacedDigitSystemFont(ofSize: toolbarSecondarySize, weight: .regular)
    /// The recorded time in the panel beside what is being recorded.
    static let recordingTime = NSFont.monospacedDigitSystemFont(ofSize: toolbarSize, weight: .medium)
    /// The recorded time beside the menu bar's stop symbol.
    static let menuBarDigits = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    static let card = NSFont.systemFont(ofSize: cardSize, weight: .medium)
    /// A mode's name under its symbol in the capture panels.
    static let modeLabel = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    /// The self-timer's seconds.
    static let countdown = NSFont.monospacedDigitSystemFont(ofSize: 48, weight: .semibold)
    /// The keys pressed, in the picture of a recording.
    static let keystrokes = NSFont.systemFont(ofSize: 28, weight: .semibold)
    /// A recording's badge on its card and in the history.
    static let cardStatus = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    /// The words of an upload's status on a card ("Uploading…", "Link copied"):
    /// the buttons' size, a step lighter, as they are read rather than pressed.
    static let uploadStatus = NSFont.systemFont(ofSize: cardSize, weight: .regular)
    /// The letters cut out of the GIF badge glyph, on its 18-unit square.
    static let gifBadge = NSFont.systemFont(ofSize: 7.6, weight: .heavy)
    /// The letters on the text style icons, in the fonts the styles set.
    static let roundedGlyph = rounded(size: 11.5, weight: .semibold)
    static let monospacedGlyph = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)

    /// The rounded system font; the plain one where it has no rounded form.
    static func rounded(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight)
        return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
    }
    /// The size readout on a pinned image.
    static let pinReadout = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .semibold)
}
