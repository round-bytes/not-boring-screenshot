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
    /// The words of the editor's bars, and the small grey ones beside them.
    static let bar = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    static let barLabel = NSFont.systemFont(ofSize: NSFont.systemFontSize - 1, weight: .medium)
    static let barHint = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    static let barCheckbox = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    static let dragMe = NSFont.systemFont(ofSize: NSFont.systemFontSize - 1, weight: .semibold)
    /// The Background panel: a section's title, the words that show more of
    /// one, what a menu there shows, None, and the checkbox.
    static let panelTitle = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    static let panelMore = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    static let panelMenu = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize + 0.5, weight: .semibold)
    static let panelNone = NSFont.systemFont(ofSize: NSFont.systemFontSize - 0.5, weight: .semibold)
    static let panelCheckbox = NSFont.systemFont(ofSize: NSFont.systemFontSize - 1)
    static let toolbarEmphasized = NSFont.systemFont(ofSize: toolbarSize, weight: .medium)
    static let toolbarSecondary = NSFont.systemFont(ofSize: toolbarSecondarySize)
    static let toolbarDigits = NSFont.monospacedDigitSystemFont(ofSize: toolbarSecondarySize, weight: .regular)
    /// The recorded time in the panel beside what is being recorded.
    static let recordingTime = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    /// The recorded time beside the menu bar's stop symbol.
    static let menuBarDigits = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    static let card = NSFont.systemFont(ofSize: cardSize, weight: .medium)
    /// How large a recording's file is, on its card.
    static let cardDetail = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    /// A mode's name under its symbol in the capture panels.
    static let modeLabel = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
    /// The size fields of a capture panel, and the × between them.
    static let sizeField = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    static let sizeTimes = NSFont.systemFont(ofSize: NSFont.systemFontSize - 2, weight: .bold)
    /// A row of the record bar's list, and its shortcut.
    static let recordRow = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    static let recordRowKey = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    /// The self-timer's seconds.
    static let countdown = NSFont.monospacedDigitSystemFont(ofSize: 34, weight: .regular)
    /// The words of a button that floats over the screen by itself.
    static let floatingPill = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    /// The keys pressed, in the picture of a recording.
    static let keystrokes: NSFont = {
        let font = NSFont.systemFont(ofSize: 45, weight: .medium)
        return font.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 45) } ?? font
    }()
    /// A recording's badge on its card and in the history.
    static let cardStatus = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
    /// The words of an upload's status on a card ("Uploading…", "Link copied"):
    /// the buttons' size, a step lighter, as they are read rather than pressed.
    static let uploadStatus = NSFont.systemFont(ofSize: cardSize, weight: .regular)
    /// The letters cut out of the GIF badge glyph, on its 18-unit square.
    static let gifBadge = NSFont.systemFont(ofSize: 7.6, weight: .heavy)
    /// The letters on the text style icons, in the fonts the styles set.
    static let textModeGlyph = NSFont.systemFont(ofSize: 14, weight: .medium)
    static let roundedGlyph = rounded(size: 11.5, weight: .semibold)
    static let monospacedGlyph = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)

    /// The rounded system font; the plain one where it has no rounded form.
    static func rounded(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight)
        return plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
    }
    /// Settings: a shortcut's keys, and the chips of a file name's elements.
    static let shortcutKeys = NSFont.systemFont(ofSize: NSFont.systemFontSize - 1, weight: .medium)
    static let nameToken = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    /// The size readout on a pinned image.
    /// The history strip: its chips, the captures' age, and Restore.
    static let history = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    static let pinReadout = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .medium)
}
