import SwiftUI

/// Settings › Annotate.
struct AnnotatePane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Pane(labelEdge: 237, spacing: 19) {
            PaneRow(String(localized: .settingsAnnotateArrowTool)) {
                Toggle(String(localized: .settingsAnnotateInverseArrow), isOn: $settings.inverseArrowDirection)
                PaneNote(String(localized: .settingsAnnotateInverseArrowNote), width: 350)
            }
            PaneRow(String(localized: .settingsAnnotatePencilTool)) {
                Toggle(String(localized: .settingsAnnotateSmoothDrawing), isOn: $settings.smoothDrawing)
            }
            PaneRow(String(localized: .settingsAnnotateBackgroundTool)) {
                Toggle(String(localized: .settingsAnnotateRememberBackground), isOn: $settings.backgroundRememberOpen)
            }
            PaneRow(String(localized: .settingsShadowLabel)) {
                Toggle(String(localized: .settingsAnnotateObjectShadow), isOn: $settings.shadowOnObjects)
            }
            PaneRow(String(localized: .settingsAnnotateCanvas)) {
                Toggle(String(localized: .settingsAnnotateAutoExpand), isOn: $settings.canvasAutoExpand)
                PaneNote(String(localized: .settingsAnnotateAutoExpandNote), width: 350)
            }
            PaneLine()
            PaneRow(String(localized: .settingsAnnotateAccessibility)) {
                Toggle(String(localized: .settingsAnnotateColorNames), isOn: $settings.showColorNames)
            }
            PaneRow(String(localized: .settingsAnnotateWindow)) {
                Toggle(String(localized: .settingsAnnotateAlwaysOnTop), isOn: $settings.editorAlwaysOnTop)
                Toggle(String(localized: .settingsAnnotateDockIcon), isOn: $settings.editorShowsDockIcon)
            }
        }
    }
}
