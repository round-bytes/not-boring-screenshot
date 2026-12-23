import AppKit
import SwiftUI

struct FinishStep: View {
    @ObservedObject var settings: AppSettings
    @StateObject private var launchAtLogin = LaunchAtLogin()

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 10) {
                Image("MenuBarIcon")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 28, height: 28)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary))
                    .accessibilityHidden(true)
                Text("It lives in your menu bar.")
                    .font(.title2.weight(.semibold))
                Text("Click this icon at the top of your screen for every capture, your pinned images and Settings.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Form {
                Toggle("Start at login", isOn: Binding(get: { launchAtLogin.isEnabled }, set: { launchAtLogin.set($0) }))
                if let error = launchAtLogin.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                LabeledContent("Save captures to") {
                    SaveFolderMenu(settings: settings)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 120)
        }
    }
}

/// A popup of common folders plus Other….
struct SaveFolderMenu: View {
    @ObservedObject var settings: AppSettings

    private var choices: [URL] {
        let fm = FileManager.default
        let common = [FileManager.SearchPathDirectory.desktopDirectory, .documentDirectory, .picturesDirectory]
            .compactMap { fm.urls(for: $0, in: .userDomainMask).first }
        var list = common
        if !list.contains(where: { $0.standardizedFileURL == settings.saveFolder.standardizedFileURL }) {
            list.insert(settings.saveFolder, at: 0)
        }
        return list
    }

    var body: some View {
        Menu(FileManager.default.displayName(atPath: settings.saveFolder.path)) {
            ForEach(choices, id: \.self) { url in
                Button(FileManager.default.displayName(atPath: url.path)) { settings.saveFolder = url }
            }
            Divider()
            Button("Other…", action: chooseOther)
        }
        .fixedSize()
    }

    private func chooseOther() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = settings.saveFolder
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            settings.saveFolder = url
        }
    }
}
