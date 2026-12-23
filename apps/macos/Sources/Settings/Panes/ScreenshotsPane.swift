import SwiftUI

struct ScreenshotsPane: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Pane {
            PaneRow("File format:") {
                PanePopUp(selection: $settings.fileFormat, title: \.title)
                PaneNote("Used when a capture is saved, dragged out or copied as a file.")
            }
            PaneRow("Retina:") {
                Toggle("Scale Retina screenshots to 1x", isOn: $settings.scaleRetinaTo1x)
            }
            PaneRow("Color management:") {
                Toggle("Convert to sRGB profile", isOn: $settings.convertToSRGB)
            }
            PaneRow("Frame:") {
                Toggle("Add 1px border to all screenshots", isOn: $settings.addBorder)
            }
            PaneGap()
            PaneRow("Self-Timer interval:") {
                PanePopUp(selection: $settings.selfTimerInterval, title: \.title)
            }
            PaneRow("Cursor:") {
                Toggle("Show cursor on screenshots", isOn: $settings.showCursorInFullscreen)
                PaneNote("Applies to fullscreen and Self-Timer captures.")
            }
            PaneRow("Screen:") {
                Toggle("Freeze screen when taking a screenshot", isOn: $settings.freezeScreen)
                PaneNote("Open menus and other things that would close stay in area, window and All-In-One captures.")
            }
            PaneRow("Crosshair mode:") {
                PanePopUp(selection: $settings.crosshairMode, title: \.title)
                PaneNote("Lines through the pointer across the whole display until you start dragging.")
                Toggle("Show magnifier", isOn: $settings.showMagnifier)
                    .padding(.leading, 18)
                    .disabled(settings.crosshairMode != .enabled)
            }
        }
    }
}
