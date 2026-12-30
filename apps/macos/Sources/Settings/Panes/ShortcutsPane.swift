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
        settings?.wantsSystemShortcuts = false
    }
}

struct ShortcutsPane: View {
    @ObservedObject var editorShortcuts: LocalShortcutStore
    @ObservedObject var recordingShortcuts: RecordingShortcutStore
    @ObservedObject var scrollingShortcuts: ScrollingShortcutStore
    let isCloudAvailable: Bool
    var settings: AppSettings?
    /// Takes ⇧⌘3, ⇧⌘4 and ⇧⌘5; false while macOS still holds one.
    var takeSystemKeys: (() -> Bool)?
    var onRestored: () -> Void = {}
    /// The list scrolls inside a fixed height, so the window stays on screen.
    var listHeight: CGFloat = ShortcutsPane.listHeight
    @State private var confirmsRestore = false
    @State private var systemHoldsKeys = false

    static let listHeight: CGFloat = 570

    var body: some View {
        VStack(spacing: 15) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    ForEach(Array(ShortcutCatalogue.groups(isCloudAvailable: isCloudAvailable).enumerated()), id: \.element.title) { index, group in
                        Section {
                            // The first group begins with the other shade.
                            rows(of: group, shadesFirst: index > 0)
                            Color.clear.frame(height: 20)
                        } header: {
                            GroupHeading(group: group)
                        }
                    }
                }
            }
            .frame(height: listHeight)
            .overlay(Rectangle().strokeBorder(Color(nsColor: .separatorColor)))

            HStack(spacing: 12) {
                if let settings { IgnoreAfterCapture(settings: settings) }
                Spacer()
                if let takeSystemKeys {
                    Button(String(localized: .settingsShortcutsUseSystem)) { systemHoldsKeys = !takeSystemKeys() }
                }
                Button(String(localized: .settingsShortcutsRestore)) { confirmsRestore = true }
            }
        }
        .padding(.horizontal, panePadding)
        .padding(.top, 12)
        .padding(.bottom, panePadding)
        .frame(width: settingsPaneWidth, alignment: .topLeading)
        .alert(String(localized: .settingsShortcutsRestoreQuestion), isPresented: $confirmsRestore) {
            Button(String(localized: .settingsShortcutsRestore), role: .destructive) {
                ShortcutDefaults.restoreAll(globals: KeyboardShortcutsStore(), editor: editorShortcuts, recording: recordingShortcuts,
                                            scrolling: scrollingShortcuts, settings: settings)
                onRestored()
            }
            Button(String(localized: .commonCancel), role: .cancel) {}
        } message: {
            Text(String(localized: .settingsShortcutsRestoreDetail))
        }
        .alert(String(localized: .settingsShortcutsSystemHeldTitle), isPresented: $systemHoldsKeys) {
            Button(String(localized: .settingsShortcutsOpenKeyboard)) { NSWorkspace.shared.open(SystemSettingsLinks.keyboardShortcuts) }
            Button(String(localized: .commonCancel), role: .cancel) {}
        } message: {
            Text(String(localized: .settingsShortcutsSystemHeldDetail))
        }
    }

    private func rows(of group: ShortcutGroup, shadesFirst: Bool) -> some View {
        // Titles, since the list is lazy: numbers would repeat in every group.
        ForEach(Array(group.rows.enumerated()), id: \.element.title) { index, row in
            VStack(spacing: 0) {
                HStack {
                    Text(String(localized: .settingsShortcutsRowLabel(name: row.title))).font(.system(size: 12.5))
                    Spacer()
                    recorder(for: row).frame(width: RecorderPlate.size.width, height: RecorderPlate.size.height)
                }
                .padding(.leading, 47)
                .padding(.trailing, 48)
                .frame(height: 38)
                .background(Color.primary.opacity(index.isMultiple(of: 2) == shadesFirst ? 0.05 : 0))
                Divider()
            }
        }
    }

    @ViewBuilder
    private func recorder(for row: ShortcutRow) -> some View {
        switch row {
        case .global(let name, let title):
            GlobalShortcutRecorder(name: name, title: title)
        case .editor(let command):
            LocalShortcutRecorder(store: editorShortcuts, command: command)
        case .recording(let command):
            LocalShortcutRecorder(store: recordingShortcuts, command: command)
        case .scrolling(let command):
            LocalShortcutRecorder(store: scrollingShortcuts, command: command)
        }
    }
}

/// Whether a "Capture Area & …" shortcut does only what it says.
private struct IgnoreAfterCapture: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Toggle(String(localized: .settingsShortcutsIgnoreAfterCapture), isOn: $settings.ignoreAfterCaptureInActionShortcuts)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 260, alignment: .leading)
    }
}

/// A group's emoji and name, which stay at the top while its rows go by.
private struct GroupHeading: View {
    let group: ShortcutGroup

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Text(verbatim: group.emoji).font(.system(size: 17)).frame(width: 20).accessibilityHidden(true)
                Text(group.title).font(.system(size: 15, weight: .semibold))
                Spacer()
            }
            .padding(.leading, 18)
            .padding(.top, 8)
            .frame(height: 52)
            Divider()
        }
        .background(.bar)
        .accessibilityAddTraits(.isHeader)
    }
}
