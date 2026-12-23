import SwiftUI

struct QuickAccessPane: View {
    @ObservedObject var settings: AppSettings
    let isCloudAvailable: Bool

    /// The pane's rows, in order. Close after uploading exists only while
    /// uploads work.
    enum Row: CaseIterable {
        case position, activeScreen, size, autoClose, dragAndDrop, cloudUpload, saveButton
    }

    static func rows(isCloudAvailable: Bool) -> [Row] {
        Row.allCases.filter { $0 != .cloudUpload || isCloudAvailable }
    }

    var body: some View {
        Pane {
            ForEach(Self.rows(isCloudAvailable: isCloudAvailable), id: \.self) { row in
                view(for: row)
            }
        }
    }

    @ViewBuilder
    private func view(for row: Row) -> some View {
        switch row {
        case .position:
            PaneRow("Position on screen:") {
                PanePopUp(selection: $settings.overlaySide, title: \.title)
            }
        case .activeScreen:
            PaneRow("Multi-display:") {
                Toggle("Move to active screen", isOn: $settings.moveOverlayToActiveScreen)
                PaneNote("Cards follow the display the pointer is on when you capture.")
            }
        case .size:
            PaneRow("Overlay size:") {
                VStack(spacing: 2) {
                    Slider(value: Binding(get: { Double(settings.overlaySize) },
                                          set: { settings.overlaySize = Int($0.rounded()) }),
                           in: 0...4, step: 1)
                        .labelsHidden()
                    HStack {
                        Text("Small")
                        Spacer()
                        Text("Large")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(width: paneControlWidth)
            }
            PaneGap()
        case .autoClose:
            PaneRow("Auto-close:") {
                Toggle("Enable", isOn: $settings.autoCloseEnabled)
            }
            PaneRow("Action:") {
                PanePopUp(selection: $settings.autoCloseAction, title: \.title)
                    .disabled(!settings.autoCloseEnabled)
            }
            PaneRow("Interval:") {
                PanePopUp(selection: $settings.autoCloseInterval, title: \.title)
                    .disabled(!settings.autoCloseEnabled)
            }
            PaneGap()
        case .dragAndDrop:
            PaneRow("Drag & drop:") {
                Toggle("Close after dragging", isOn: $settings.closeAfterDragging)
                PaneNote("Hold Option as you drop to keep the card.")
            }
        case .cloudUpload:
            PaneRow("Cloud upload:") {
                Toggle("Close after uploading", isOn: $settings.closeAfterUploading)
            }
        case .saveButton:
            PaneRow("Save button:") {
                PanePopUp(selection: $settings.saveButtonBehavior, title: \.title)
                PaneNote("Option-click Save to do the other.")
            }
        }
    }
}
