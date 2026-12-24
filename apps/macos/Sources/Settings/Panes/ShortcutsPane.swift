import KeyboardShortcuts
import SwiftUI

/// Puts every shortcut back to the app's defaults: the global ones through
/// `globals`, the editor's in `editor`, those for choosing what to record in
/// `recording`, a scrolling capture's in `scrolling`. The app then holds none of the system's screenshot keys, so
/// the welcome guide's record of the ones it took is emptied too.
@MainActor
enum ShortcutDefaults {
    static func restoreAll(globals: ShortcutStoring, editor: LocalShortcutStore, recording: RecordingShortcutStore,
                           scrolling: ScrollingShortcutStore, settings: AppSettings? = nil) {
        for name in KeyboardShortcuts.Name.allNames {
            globals.setShortcut(name.initialShortcut, for: name)
        }
        editor.restoreDefaults()
        recording.restoreDefaults()
        scrolling.restoreDefaults()
        settings?.claimedSystemShortcuts = []
    }
}

struct ShortcutsPane: View {
    @ObservedObject var editorShortcuts: LocalShortcutStore
    @ObservedObject var recordingShortcuts: RecordingShortcutStore
    @ObservedObject var scrollingShortcuts: ScrollingShortcutStore
    let isCloudAvailable: Bool
    var settings: AppSettings?
    /// The list scrolls inside a fixed height, so the window stays on screen.
    var listHeight: CGFloat = ShortcutsPane.listHeight
    @State private var confirmsRestore = false

    static let listHeight: CGFloat = 420

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Form {
                ForEach(ShortcutCatalogue.groups(isCloudAvailable: isCloudAvailable), id: \.title) { group in
                    Section(group.title) {
                        ForEach(Array(group.rows.enumerated()), id: \.offset) { _, row in
                            LabeledContent(row.title) { recorder(for: row) }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: listHeight)

            HStack(alignment: .top) {
                PaneNote("To use ⇧⌘3, ⇧⌘4 or ⇧⌘5, first turn off the matching screenshot shortcuts in System Settings › Keyboard › Keyboard Shortcuts › Screenshots.")
                Spacer(minLength: 16)
                Button("Restore Defaults…") { confirmsRestore = true }
            }
            .padding(.horizontal, 20)
        }
        .padding(.bottom, 20)
        .frame(width: settingsPaneWidth, alignment: .topLeading)
        .alert("Restore the default shortcuts?", isPresented: $confirmsRestore) {
            Button("Restore Defaults", role: .destructive) {
                ShortcutDefaults.restoreAll(globals: KeyboardShortcutsStore(), editor: editorShortcuts, recording: recordingShortcuts,
                                            scrolling: scrollingShortcuts, settings: settings)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every shortcut goes back to how the app came.")
        }
    }

    @ViewBuilder
    private func recorder(for row: ShortcutRow) -> some View {
        switch row {
        case .global(let name, _):
            KeyboardShortcuts.Recorder(for: name)
        case .editor(let command):
            LocalShortcutRecorder(store: editorShortcuts, command: command)
        case .recording(let command):
            LocalShortcutRecorder(store: recordingShortcuts, command: command)
        case .scrolling(let command):
            LocalShortcutRecorder(store: scrollingShortcuts, command: command)
        }
    }
}
