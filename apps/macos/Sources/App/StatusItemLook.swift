import AppKit

/// What the app's item in the menu bar looks like, and does when clicked.
enum StatusItemLook: Equatable {
    /// The app's glyph; a click opens the menu.
    case menu
    /// A stop symbol, with the time beside it when there is one; a click
    /// stops the recording.
    case recording(time: String?)

    /// Makes the menu bar's button look it.
    @MainActor
    func dress(_ button: NSButton) {
        switch self {
        case .menu:
            // The pane with its curled corner, as a template image.
            let image = NSImage(named: "MenuBarIcon")
            image?.isTemplate = true
            image?.accessibilityDescription = "Not Boring Screenshot"
            button.image = image
            button.title = ""
            button.toolTip = nil
        case .recording(let time):
            button.image = Icon.image(.stopRecording, String(localized: .menuStopRecording), for: .menuBar)
            button.title = time ?? ""
            button.font = Typography.menuBarDigits
            button.toolTip = String(localized: .menuStopRecording)
        }
        button.imageHugsTitle = true
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
    }
}
