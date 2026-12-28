import AppKit

/// Turns Do Not Disturb on for a recording and off after it.
@MainActor
protocol FocusControlling: AnyObject {
    /// False when it could not be done.
    func setDoNotDisturb(_ on: Bool) async -> Bool
}

/// macOS gives apps no call for Do Not Disturb. A shortcut can set a Focus,
/// so two that the user makes once, with these names, are run.
final class ShortcutsFocus: FocusControlling {
    /// The names the settings pane and the notice ask for.
    static var onName: String { String(localized: .recordingFocusShortcutOn) }
    static var offName: String { String(localized: .recordingFocusShortcutOff) }

    func setDoNotDisturb(_ on: Bool) async -> Bool {
        let name = on ? Self.onName : Self.offName
        return await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }.value
    }

    static func openShortcuts() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Shortcuts.app"))
    }
}
