import SwiftUI

struct ScreenshotsPane: View {
    @ObservedObject var settings: AppSettings

    private var presets: [BackgroundPreset] { BackgroundStore(directory: nil, settings: settings).presets }

    /// A preset deleted in the editor reads as None.
    private var preset: Binding<UUID?> {
        Binding(get: { presets.contains { $0.id == settings.screenshotBackgroundPreset } ? settings.screenshotBackgroundPreset : nil },
                set: { settings.screenshotBackgroundPreset = $0 })
    }

    var body: some View {
        Pane {
            PaneRow(String(localized: .settingsScreenshotsFileFormat)) {
                PanePopUp(selection: $settings.fileFormat, title: \.title)
                PaneNote(String(localized: .settingsScreenshotsFileFormatNote))
            }
            PaneRow(String(localized: .settingsRetina)) {
                Toggle(String(localized: .settingsScreenshotsScaleRetina), isOn: $settings.scaleRetinaTo1x)
            }
            PaneRow(String(localized: .settingsScreenshotsColorManagement)) {
                Toggle(String(localized: .settingsScreenshotsSrgb), isOn: $settings.convertToSRGB)
            }
            PaneRow(String(localized: .settingsScreenshotsFrame)) {
                Toggle(String(localized: .settingsScreenshotsBorder), isOn: $settings.addBorder)
            }
            PaneRow(String(localized: .settingsScreenshotsPreset)) {
                PanePopUp(selection: preset, options: [(String(localized: .commonNone), UUID?.none)]
                          + presets.map { ($0.name, Optional($0.id)) })
                PaneNote(presets.isEmpty ? String(localized: .settingsScreenshotsPresetEmpty)
                                         : String(localized: .settingsScreenshotsPresetNote))
            }
            PaneGap()
            PaneRow(String(localized: .settingsScreenshotsSelfTimer)) {
                PanePopUp(selection: $settings.selfTimerInterval, title: \.title)
            }
            PaneRow(String(localized: .settingsCursor)) {
                Toggle(String(localized: .settingsScreenshotsShowCursor), isOn: $settings.showCursorInFullscreen)
                PaneNote(String(localized: .settingsScreenshotsShowCursorNote))
            }
            PaneRow(String(localized: .settingsScreenshotsScreen)) {
                Toggle(String(localized: .settingsScreenshotsFreeze), isOn: $settings.freezeScreen)
                PaneNote(String(localized: .settingsScreenshotsFreezeNote))
            }
            PaneRow(String(localized: .settingsScreenshotsCrosshair)) {
                PanePopUp(selection: $settings.crosshairMode, title: \.title)
                PaneNote(String(localized: .settingsScreenshotsCrosshairNote))
                Toggle(String(localized: .settingsScreenshotsMagnifier), isOn: $settings.showMagnifier)
                    .padding(.leading, 18)
                    .disabled(settings.crosshairMode == .disabled)
            }
        }
    }
}
