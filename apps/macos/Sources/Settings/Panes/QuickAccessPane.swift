import SwiftUI

struct QuickAccessPane: View {
    @ObservedObject var settings: AppSettings
    let isCloudAvailable: Bool

    private static let controlWidth: CGFloat = 194

    /// The pane's rows, in order. Close after uploading exists only while
    /// uploads work.
    enum Row: CaseIterable {
        case position, activeScreen, size, autoClose, dragAndDrop, cloudUpload, saveButton
    }

    static func rows(isCloudAvailable: Bool) -> [Row] {
        Row.allCases.filter { $0 != .cloudUpload || isCloudAvailable }
    }

    var body: some View {
        Pane(labelEdge: 274) {
            ForEach(Self.rows(isCloudAvailable: isCloudAvailable), id: \.self) { row in
                view(for: row)
            }
        }
    }

    @ViewBuilder
    private func view(for row: Row) -> some View {
        switch row {
        case .position:
            PaneRow(String(localized: .settingsQuickAccessPosition)) {
                PanePopUp(selection: $settings.overlaySide, title: \.title, width: Self.controlWidth)
            }
        case .activeScreen:
            PaneRow(String(localized: .settingsQuickAccessMultiDisplay)) {
                Toggle(String(localized: .settingsQuickAccessMoveToActive), isOn: $settings.moveOverlayToActiveScreen)
                PaneNote(String(localized: .settingsQuickAccessMoveToActiveNote))
            }
        case .size:
            PaneRow(String(localized: .settingsQuickAccessOverlaySizeLabel)) {
                PaneSlider(String(localized: .settingsQuickAccessOverlaySize), value: Binding(get: { Double(settings.overlaySize) }, set: { settings.overlaySize = Int($0.rounded()) }),
                           in: 0...4, step: 1, width: Self.controlWidth)
            }
            PaneLine()
        case .autoClose:
            PaneRow(String(localized: .settingsQuickAccessAutoClose)) {
                Toggle(String(localized: .settingsQuickAccessEnable), isOn: $settings.autoCloseEnabled)
                Group {
                    PaneSubrow(label: String(localized: .settingsQuickAccessAction), labelWidth: 45) {
                        PanePopUp(selection: $settings.autoCloseAction, title: \.title, width: 140)
                    }
                    PaneSubrow(label: String(localized: .settingsQuickAccessInterval), labelWidth: 45) {
                        PanePopUp(selection: $settings.autoCloseInterval, title: \.title, width: 140)
                    }
                }
                .disabled(!settings.autoCloseEnabled)
            }
        case .dragAndDrop:
            PaneRow(String(localized: .settingsQuickAccessDragAndDrop)) {
                Toggle(String(localized: .settingsQuickAccessCloseAfterDragging), isOn: $settings.closeAfterDragging)
                PaneNote(String(localized: .settingsQuickAccessCloseAfterDraggingNote))
            }
        case .cloudUpload:
            PaneRow(String(localized: .settingsQuickAccessCloudUpload)) {
                Toggle(String(localized: .settingsQuickAccessCloseAfterUploading), isOn: $settings.closeAfterUploading)
            }
        case .saveButton:
            PaneRow(String(localized: .settingsQuickAccessSaveButton)) {
                PanePopUp(selection: $settings.saveButtonBehavior, title: \.title, width: Self.controlWidth)
                PaneNote(String(localized: .settingsQuickAccessSaveButtonNote))
            }
        }
    }
}
