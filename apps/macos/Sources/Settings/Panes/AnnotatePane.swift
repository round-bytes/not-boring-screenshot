import SwiftUI

/// Settings › Annotate.
struct AnnotatePane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Pane {
            PaneRow("Arrow tool:") {
                Toggle("Inverse arrow direction", isOn: $settings.inverseArrowDirection)
                PaneNote("Hold Option while drawing an arrow for the other direction.")
            }
            PaneRow("Pencil tool:") {
                Toggle("Smooth drawing", isOn: $settings.smoothDrawing)
            }
            PaneRow("Background tool:") {
                Toggle("Remember if tool was opened", isOn: $settings.backgroundRememberOpen)
            }
            PaneRow("Shadow:") {
                Toggle("Draw shadow on objects", isOn: $settings.shadowOnObjects)
            }
            PaneRow("Canvas:") {
                Toggle("Automatically expand", isOn: $settings.canvasAutoExpand)
            }
            PaneGap()
            PaneRow("Accessibility:") {
                Toggle("Show color names", isOn: $settings.showColorNames)
            }
            PaneRow("Window:") {
                Toggle("Always on top", isOn: $settings.editorAlwaysOnTop)
                Toggle("Show Dock icon", isOn: $settings.editorShowsDockIcon)
            }
        }
    }
}
