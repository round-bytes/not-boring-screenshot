import SwiftUI

struct AdvancedPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Pane {
            PaneRow("File name:") {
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
            PaneRow("All-In-One:") {
                Toggle("Remember last selection", isOn: $settings.rememberAllInOneSelection)
            }
        }
    }
}
