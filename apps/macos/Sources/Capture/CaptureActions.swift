import AppKit
import UniformTypeIdentifiers

/// Asks the user where to save. A protocol so tests never show a panel.
protocol SavePanelPresenting {
    /// nil when the user cancels.
    func chooseURL(suggestedName: String) -> URL?
}

/// The standard Save panel, starting in the save folder.
struct SystemSavePanel: SavePanelPresenting {
    let settings: AppSettings

    func chooseURL(suggestedName: String) -> URL? {
        MainActor.assumeIsolated {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedName
            panel.allowedContentTypes = [settings.fileFormat.utType]
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: settings.saveFolder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                panel.directoryURL = settings.saveFolder
            }
            ScreenPresence.activateApp()
            return panel.runModal() == .OK ? panel.url : nil
        }
    }
}

/// Makes the converted file Copy offers when the export format is not PNG
/// (the drag-copy janitor, which also cleans it up).
@MainActor
protocol ExportCopying: AnyObject {
    func clipboardCopy(_ capture: Capture, name: String, format: ExportFormat) -> URL?
}

extension DragCopyJanitor: ExportCopying {}

/// What a person can do with a finished capture: copy, save, delete.
final class CaptureActions {
    private let settings: AppSettings
    private let pasteboard: NSPasteboard
    private let savePanel: SavePanelPresenting
    private let fileManager: FileManager
    private let exportCopies: ExportCopying?
    let names: CaptureNames

    init(settings: AppSettings, pasteboard: NSPasteboard = .general, savePanel: SavePanelPresenting, fileManager: FileManager = .default,
         exportCopies: ExportCopying? = nil, names: CaptureNames? = nil) {
        self.names = names ?? CaptureNames(settings: settings)
        self.settings = settings
        self.pasteboard = pasteboard
        self.savePanel = savePanel
        self.fileManager = fileManager
        self.exportCopies = exportCopies
    }

    /// Puts the image data and a file URL on the pasteboard, as one item, or
    /// only one of them (Settings → Advanced → Copy to clipboard). Both
    /// always describe the same pixels. With PNG the saved file's URL is
    /// used only when its bytes match the session file, else the session
    /// file's own. With another format the file is a converted copy.
    func copy(_ capture: Capture) {
        let mode = settings.clipboardMode
        let data = try? Data(contentsOf: capture.fileURL)
        var url: URL?
        if mode.includesFile {
            url = fileToOffer(for: capture, sessionData: data)
        }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if mode.includesImage, let data {
            item.setData(data, forType: .png)
        }
        if let url {
            item.setString(url.absoluteString, forType: .fileURL)
        }
        pasteboard.writeObjects([item])
    }

    private func fileToOffer(for capture: Capture, sessionData: Data?) -> URL? {
        let format = settings.fileFormat
        guard format == .png else {
            let name = exportName(for: capture)
            return MainActor.assumeIsolated { exportCopies?.clipboardCopy(capture, name: name, format: format) }
        }
        if let saved = capture.savedURL, let sessionData, (try? Data(contentsOf: saved)) == sessionData {
            return saved
        }
        return capture.fileURL
    }

    /// Copies the capture into the save folder under a generated name. Falls
    /// back to the Save panel when the folder is missing or not writable.
    /// Returns nil when the user cancels the panel.
    func save(_ capture: Capture) throws -> URL? {
        names.settle(capture.id, isSaving: true)
        if let stale = replaceableStaleFile(of: capture) {
            try replace(stale, with: capture)
            return stale
        }
        do {
            return try copyIntoExportLocation(capture)
        } catch {
            return try saveAs(capture)
        }
    }

    /// Save without ever asking: into the export location, or an error when
    /// that is missing or not writable. For saves nobody is watching
    /// (auto-close's Save and Close).
    func saveToExportLocation(_ capture: Capture) throws -> URL {
        names.settle(capture.id, isSaving: true)
        if let stale = replaceableStaleFile(of: capture) {
            try replace(stale, with: capture)
            return stale
        }
        return try copyIntoExportLocation(capture)
    }

    /// After an edit, Save replaces the earlier saved version, as a
    /// document's Save does, so the unedited file does not linger.
    private func replaceableStaleFile(of capture: Capture) -> URL? {
        guard capture.savedURL == nil, let stale = capture.staleSavedURL, fileManager.fileExists(atPath: stale.path) else { return nil }
        return stale
    }

    private func copyIntoExportLocation(_ capture: Capture) throws -> URL {
        let folder = settings.saveFolder
        guard isUsableFolder(folder) else {
            throw CaptureError.failed("The export location “\(folder.lastPathComponent)” is missing or cannot be written to.")
        }
        let destination = FileNaming.uniqueURL(in: folder, name: suggestedName(for: capture)) { fileManager.fileExists(atPath: $0.path) }
        try write(capture, as: settings.fileFormat, to: destination)
        return destination
    }

    /// Asks where to save, then copies the capture there.
    func saveAs(_ capture: Capture) throws -> URL? {
        guard let destination = savePanel.chooseURL(suggestedName: suggestedName(for: capture)) else { return nil }
        // The panel has already asked the user to confirm replacing a file.
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try write(capture, as: format(of: destination), to: destination)
        return destination
    }

    /// The capture's pixels, from its session file, written as `format`.
    private func write(_ capture: Capture, as format: ExportFormat, to destination: URL) throws {
        try ExportFormat.export(capture.fileURL, scale: capture.scale, as: format, to: destination, fileManager: fileManager)
    }

    /// The format a file's name asks for; the export format when its
    /// extension is not one of ours.
    private func format(of url: URL) -> ExportFormat {
        ExportFormat(fileExtension: url.pathExtension) ?? settings.fileFormat
    }

    /// Replaces `destination` with the capture in one step. The file keeps
    /// its name and its format, as a document's Save does.
    private func replace(_ destination: URL, with capture: Capture) throws {
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString)-\(destination.lastPathComponent)", isDirectory: false)
        do {
            try write(capture, as: format(of: destination), to: temp)
            _ = try fileManager.replaceItemAt(destination, withItemAt: temp)
        } catch {
            try? fileManager.removeItem(at: temp)
            throw error
        }
    }

    /// Removes the session file. A file the user saved elsewhere is kept.
    func delete(_ capture: Capture) {
        try? fileManager.removeItem(at: capture.fileURL)
    }

    /// The capture's name, "@2x" for a Retina capture when that is on, and
    /// the export format's extension.
    func suggestedName(for capture: Capture) -> String {
        FileNaming.fileName(names.name(for: capture), scale: capture.scale, retinaSuffix: settings.retinaSuffix, format: settings.fileFormat)
    }

    /// The name a file of this capture gets when it leaves the app (drag,
    /// clipboard): the name it was saved under if any, else its own, with the export format's extension.
    func exportName(for capture: Capture) -> String {
        guard let saved = capture.savedName else { return suggestedName(for: capture) }
        return FileNaming.name(saved, as: settings.fileFormat)
    }

    private func isUsableFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && fileManager.isWritableFile(atPath: url.path)
    }
}
