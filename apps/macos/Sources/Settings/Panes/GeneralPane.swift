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
        Pane {
            PaneRow("Startup:") {
                Toggle("Start at login", isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) }))
                if let message = launchAtLogin.errorMessage {
                    PaneNote(message)
                }
            }
            PaneRow("Sounds:") {
                Toggle("Play sounds", isOn: $settings.playSounds)
            }
            PaneRow("Shutter sound:") {
                PanePopUp(selection: $settings.shutterSound, title: \.title) { [sound] chosen in
                    sound?.play(chosen)
                }
                .disabled(!settings.playSounds)
            }
            PaneRow("Menu bar:") {
                Toggle("Show icon", isOn: $settings.showMenuBarIcon)
            }
            PaneGap()
            PaneRow("Export location:") {
                ExportLocationPopUp(settings: settings)
            }
            PaneRow("Desktop icons:") {
                Toggle("Hide while capturing", isOn: $settings.hideDesktopIconsWhileCapturing)
            }
            PaneGap()
            PaneRow("After capture:") {
                AfterCaptureTable(settings: settings, rows: AfterCaptureAction.rows(isCloudAvailable: isCloudAvailable))
            }
        }
        .onAppear { launchAtLogin.refresh() }
    }
}

/// One row per action with a Screenshot checkbox, as a bordered table.
struct AfterCaptureTable: View {
    @ObservedObject var settings: AppSettings
    let rows: [AfterCaptureAction]

    private let checkColumn: CGFloat = 96

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Action")
                Spacer()
                Text("Screenshot").frame(width: checkColumn)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            Divider()
            ForEach(Array(rows.enumerated()), id: \.element) { index, action in
                HStack {
                    Text(action.title)
                    Spacer()
                    Toggle(action.title, isOn: Binding(get: { settings[keyPath: action.setting] },
                                                       set: { settings[keyPath: action.setting] = $0 }))
                        .labelsHidden()
                        .frame(width: checkColumn)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(index.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.04))
            }
        }
        .frame(width: 340)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)))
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
        return folders.map { (fm.displayName(atPath: $0.path), Optional($0)) } + [("Other…", nil)]
    }

    var body: some View {
        PanePopUp(selection: Binding<URL?>(
            get: {
                let current = settings.saveFolder.standardizedFileURL
                return options.compactMap(\.value).first { $0.standardizedFileURL == current }
            },
            set: { url in if let url { settings.saveFolder = url } }),
                  options: options,
                  onPick: { url in if url == nil { chooseOther() } })
    }

    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolder
        panel.prompt = "Choose"
        ScreenPresence.activateApp()
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveFolder = url
        }
    }
}
