import AppKit
import ServiceManagement
import SwiftUI

/// Mirrors the live login-item status rather than storing a flag, so it stays
/// correct if the user changes it in System Settings.
final class LaunchAtLogin: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var errorMessage: String?

    init() { refresh() }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func set(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }
}

struct GeneralPane: View {
    @ObservedObject var settings: AppSettings
    /// Plays the shutter sound chosen in the popup.
    let sound: SoundPlaying?
    let isCloudAvailable: Bool
    @StateObject private var launchAtLogin = LaunchAtLogin()

    var body: some View {
        Pane(labelEdge: 264) {
            PaneRow(String(localized: .settingsGeneralStartup)) {
                Toggle(String(localized: .settingsGeneralStartAtLogin), isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) }))
                if let message = launchAtLogin.errorMessage {
                    PaneNote(message)
                }
            }
            PaneRow(String(localized: .settingsGeneralSounds)) {
                Toggle(String(localized: .settingsGeneralPlaySounds), isOn: $settings.playSounds)
                PaneSubrow(label: String(localized: .settingsGeneralShutterSound)) {
                    PanePopUp(selection: $settings.shutterSound, title: \.title, width: 133) { [sound] chosen in
                        sound?.play(chosen)
                    }
                    .disabled(!settings.playSounds)
                }
            }
            PaneRow(String(localized: .settingsMenuBar)) {
                Toggle(String(localized: .settingsGeneralShowIcon), isOn: $settings.showMenuBarIcon)
            }
            PaneLine()
            PaneRow(String(localized: .settingsGeneralExportLocation)) {
                ExportLocationPopUp(settings: settings).controlSize(.large)
            }
            PaneRow(String(localized: .settingsGeneralDesktopIcons)) {
                Toggle(String(localized: .settingsGeneralHideWhileCapturing), isOn: $settings.hideDesktopIconsWhileCapturing)
            }
            PaneLine()
            PaneRow(String(localized: .settingsGeneralAfterCapture)) {
                PaneNote(String(localized: .settingsGeneralAfterCaptureNote)).frame(width: 200, alignment: .leading)
            }
            AfterCaptureTable(settings: settings, rows: AfterCaptureAction.rows(isCloudAvailable: isCloudAvailable))
                .frame(maxWidth: .infinity)
                .padding(.bottom, panePadding)
        }
        .onAppear { launchAtLogin.refresh() }
    }
}

/// One row per action with a checkbox for screenshots and one for
/// recordings, as a bordered table.
struct AfterCaptureTable: View {
    @ObservedObject var settings: AppSettings
    let rows: [AfterCaptureAction]

    private static let checkColumns: (screenshot: CGFloat, recording: CGFloat) = (82, 76)
    private static let size = (width: CGFloat(340), header: CGFloat(28), row: CGFloat(26))

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(String(localized: .settingsGeneralScreenshotColumn)).frame(width: Self.checkColumns.screenshot)
                rule
                Text(String(localized: .settingsGeneralRecordingColumn)).frame(width: Self.checkColumns.recording)
                rule
                Text(String(localized: .settingsGeneralAction)).padding(.leading, 6)
                Spacer(minLength: 0)
            }
            .font(.system(size: NSFont.smallSystemFontSize, weight: .medium))
            .frame(height: Self.size.header)
            Divider()
            ForEach(Array(rows.enumerated()), id: \.element) { index, action in
                HStack(spacing: 0) {
                    box(String(localized: .settingsGeneralActionScreenshots(action: action.title)), action.setting)
                        .frame(width: Self.checkColumns.screenshot)
                    box(String(localized: .settingsGeneralActionRecordings(action: action.title)), action.recordingSetting)
                        .frame(width: Self.checkColumns.recording)
                    Text(action.title).font(.callout).padding(.leading, 6)
                    Spacer(minLength: 0)
                }
                .frame(height: Self.size.row)
                .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.05))
            }
        }
        .frame(width: Self.size.width)
        .overlay(Rectangle().strokeBorder(Color(nsColor: .separatorColor)))
    }

    /// Between two headings.
    private var rule: some View {
        Divider().frame(height: 16)
    }

    /// A dash where there is nothing to choose.
    @ViewBuilder private func box(_ name: String, _ setting: ReferenceWritableKeyPath<AppSettings, Bool>?) -> some View {
        if let setting {
            Toggle(name, isOn: Binding(get: { settings[keyPath: setting] }, set: { settings[keyPath: setting] = $0 }))
                .labelsHidden()
        } else {
            Text(verbatim: "–").foregroundStyle(.secondary).accessibilityHidden(true)
        }
    }
}

/// The export folder as a popup: the current folder, Desktop, Documents,
/// Pictures, then Other… to choose any folder.
struct ExportLocationPopUp: View {
    @ObservedObject var settings: AppSettings

    private var options: [(title: String, value: URL?)] {
        let fm = FileManager.default
        var folders = [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .picturesDirectory]
            .compactMap { fm.urls(for: $0, in: .userDomainMask).first }
        if !folders.contains(where: { $0.standardizedFileURL == settings.saveFolder.standardizedFileURL }) {
            folders.insert(settings.saveFolder, at: 0)
        }
        return folders.map { (fm.displayName(atPath: $0.path), Optional($0)) } + [(String(localized: .settingsOther), nil)]
    }

    var body: some View {
        PanePopUp(selection: Binding<URL?>(
            get: {
                let current = settings.saveFolder.standardizedFileURL
                return options.compactMap(\.value).first { $0.standardizedFileURL == current }
            },
            set: { url in if let url { settings.saveFolder = url } }),
                  options: options, width: paneControlWidth, image: { $0.map(Self.icon) },
                  onPick: { url in if url == nil { chooseOther() } })
    }

    private static func icon(of folder: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: folder.path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolder
        panel.prompt = String(localized: .commonChoose)
        ScreenPresence.activateApp()
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveFolder = url
        }
    }
}
