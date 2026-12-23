import SwiftUI

struct AdvancedPane: View {
    @ObservedObject var settings: AppSettings
    @State private var editsName = false

    /// Automatic, then every language this version of macOS reads, by name.
    private static let languages: [(title: String, value: String?)] = [("Detect Automatically", nil)]
        + VisionTextRecognizer.languages.map { (Locale.current.localizedString(forIdentifier: $0) ?? $0, $0) }
        .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }

    var body: some View {
        Pane {
            PaneRow("File name:") {
                Button("Edit…") { editsName = true }
                    .accessibilityLabel("Edit file name")
                Toggle("Ask for name after every capture", isOn: $settings.askForNameAfterCapture)
                Toggle("Add “@2x” suffix to Retina screenshots", isOn: $settings.retinaSuffix)
            }
            PaneRow("Copy to clipboard:") {
                PanePopUp(selection: $settings.clipboardMode, title: \.title)
                PaneNote("What Copy puts on the clipboard: the picture, the file, or both.")
            }
            PaneGap()
            PaneRow("Pinned screenshots:") {
                Toggle("Rounded corners", isOn: $settings.pinRoundedCorners)
                Toggle("Shadow", isOn: $settings.pinShadow)
                Toggle("Border", isOn: $settings.pinBorder)
            }
            PaneGap()
            PaneRow("Keep history:") {
                PaneStops(selection: $settings.historyRetention, title: \.title)
                PaneNote("Captures stay in Capture History on this Mac only, for this long. A shorter time deletes older ones at once; Never deletes them all.")
            }
            PaneGap()
            PaneRow("All-In-One:") {
                Toggle("Remember last selection", isOn: $settings.rememberAllInOneSelection)
            }
            PaneGap()
            PaneRow("Text recognition:") {
                PanePopUp(selection: Binding(get: { VisionTextRecognizer.usable(settings.ocrLanguage) }, set: { settings.ocrLanguage = $0 }),
                          options: Self.languages)
                    .accessibilityLabel("Language")
                Toggle("Keep line breaks", isOn: $settings.ocrKeepLineBreaks)
                Toggle("Detect links", isOn: $settings.ocrDetectLinks)
                PaneNote("Text is read on this Mac. When it is a single link, the notice offers to open it.")
            }
        }
        .sheet(isPresented: $editsName) { NameTemplateSheet(settings: settings) }
    }
}
