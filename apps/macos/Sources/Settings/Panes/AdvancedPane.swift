import SwiftUI

struct AdvancedPane: View {
    @ObservedObject var settings: AppSettings
    @State private var editsName = false

    /// Automatic, then every language this version of macOS reads, by name.
    private static let languages: [(title: String, value: String?)] = [(String(localized: .settingsAdvancedDetectAutomatically), nil)]
        + VisionTextRecognizer.languages.map { (Locale.current.localizedString(forIdentifier: $0) ?? $0, $0) }
        .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }

    var body: some View {
        Pane {
            PaneRow(String(localized: .settingsAdvancedFileName)) {
                Button(String(localized: .commonEdit)) { editsName = true }
                    .accessibilityLabel(String(localized: .settingsAdvancedEditFileName))
                Toggle(String(localized: .settingsAdvancedAskForName), isOn: $settings.askForNameAfterCapture)
                Toggle(String(localized: .settingsAdvancedRetinaSuffix), isOn: $settings.retinaSuffix)
            }
            PaneRow(String(localized: .settingsAdvancedCopyToClipboard)) {
                PanePopUp(selection: $settings.clipboardMode, title: \.title)
                PaneNote(String(localized: .settingsAdvancedCopyToClipboardNote))
            }
            PaneGap()
            PaneRow(String(localized: .settingsAdvancedPinned)) {
                Toggle(String(localized: .settingsAdvancedRoundedCorners), isOn: $settings.pinRoundedCorners)
                Toggle(String(localized: .commonShadow), isOn: $settings.pinShadow)
                Toggle(String(localized: .settingsAdvancedBorder), isOn: $settings.pinBorder)
            }
            PaneGap()
            PaneRow(String(localized: .settingsAdvancedKeepHistory)) {
                PaneStops(selection: $settings.historyRetention, title: \.title)
                PaneNote(String(localized: .settingsAdvancedKeepHistoryNote))
            }
            PaneGap()
            PaneRow(String(localized: .settingsAdvancedApiLabel)) {
                Toggle(String(localized: .settingsAdvancedApi), isOn: $settings.urlAPIEnabled)
                PaneNote(String(localized: .settingsAdvancedApiNote))
            }
            PaneGap()
            PaneRow(String(localized: .settingsAdvancedAllInOneLabel)) {
                Toggle(String(localized: .settingsRememberLastSelection), isOn: $settings.rememberAllInOneSelection)
            }
            PaneGap()
            PaneRow(String(localized: .settingsAdvancedTextRecognition)) {
                PanePopUp(selection: Binding(get: { VisionTextRecognizer.usable(settings.ocrLanguage) }, set: { settings.ocrLanguage = $0 }),
                          options: Self.languages)
                    .accessibilityLabel(String(localized: .settingsAdvancedLanguage))
                Toggle(String(localized: .settingsAdvancedKeepLineBreaks), isOn: $settings.ocrKeepLineBreaks)
                Toggle(String(localized: .settingsAdvancedDetectLinks), isOn: $settings.ocrDetectLinks)
                PaneNote(String(localized: .settingsAdvancedTextRecognitionNote))
            }
        }
        .sheet(isPresented: $editsName) { NameTemplateSheet(settings: settings) }
    }
}
