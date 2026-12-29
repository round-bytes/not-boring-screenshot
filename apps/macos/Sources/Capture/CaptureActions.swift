import AppKit
import UniformTypeIdentifiers

/// Asks the user where to save. A protocol so tests never show a panel.
protocol SavePanelPresenting {
    /// nil when the user cancels. The file keeps the type its suggested
    /// name has.
    func chooseURL(suggestedName: String) -> URL?
    /// The same, for the editor's Save As, which also offers a project.
    func chooseURL(suggestedName: String, offeringProject: Bool) -> URL?
}

extension SavePanelPresenting {
    func chooseURL(suggestedName: String, offeringProject: Bool) -> URL? {
        chooseURL(suggestedName: suggestedName)
    }
}

/// The standard Save panel, starting in the save folder.
struct SystemSavePanel: SavePanelPresenting {
    let settings: AppSettings

    func chooseURL(suggestedName: String) -> URL? {
        chooseURL(suggestedName: suggestedName, offeringProject: false)
    }

    func chooseURL(suggestedName: String, offeringProject: Bool) -> URL? {
        MainActor.assumeIsolated {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedName
            panel.allowedContentTypes = [UTType(filenameExtension: (suggestedName as NSString).pathExtension) ?? settings.fileFormat.utType]
            panel.canCreateDirectories = true
            panel.isExtensionHidden = false
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: settings.saveFolder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                panel.directoryURL = settings.saveFolder
            }
            let chooser = offeringProject ? panel.allowedContentTypes.first.map { SaveFormatChooser(panel: panel, image: $0) } : nil
            panel.accessoryView = chooser?.view
            ScreenPresence.activateApp()
            return withExtendedLifetime(chooser) { panel.runModal() == .OK ? panel.url : nil }
        }
    }
}

/// Makes the file Copy offers for a recording, and when the export format is
/// not PNG (the drag-copy janitor, which also cleans it up).
@MainActor
protocol ExportCopying: AnyObject {
    func clipboardCopy(_ capture: Capture, name: String, format: ExportFormat?) -> URL?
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
    ///
    /// A recording is only ever its file, whatever the setting says.
    ///
    /// False when there was nothing to put there: the clipboard is as it was.
    @discardableResult
    func copy(_ capture: Capture) -> Bool {
        guard !capture.media.isRecording else { return copyFile(capture) }
        let mode = settings.clipboardMode
        let data = try? Data(contentsOf: capture.fileURL)
        var url: URL?
        if mode.includesFile {
            url = fileToOffer(for: capture, sessionData: data)
        }
        return offer(picture: mode.includesImage ? data : nil, file: url)
    }

    private func offer(picture: Data?, file: URL?) -> Bool {
        let file = file.flatMap { fileManager.fileExists(atPath: $0.path) ? $0 : nil }
        guard picture != nil || file != nil else { return false }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if let picture {
            item.setData(picture, forType: .png)
        }
        if let file {
            item.setString(file.absoluteString, forType: .fileURL)
        }
        return pasteboard.writeObjects([item])
    }

    /// The saved file, or a copy under the recording's name. The bytes are
    /// never read: a recording may be larger than memory.
    private func copyFile(_ capture: Capture) -> Bool {
        let saved = capture.savedURL.flatMap { fileManager.fileExists(atPath: $0.path) ? $0 : nil }
        let name = exportName(for: capture)
        let url = saved ?? MainActor.assumeIsolated { exportCopies?.clipboardCopy(capture, name: name, format: nil) } ?? capture.fileURL
        return offer(picture: nil, file: url)
    }

    /// The format this capture leaves the app in; nil for a recording, whose
    /// file is copied as it is.
    func exportFormat(for capture: Capture) -> ExportFormat? {
        capture.media.isRecording ? nil : settings.fileFormat.fitting(capture.pixelSize)
    }

    private func fileExtension(for capture: Capture) -> String {
        exportFormat(for: capture)?.fileExtension ?? capture.media.fileExtension
    }

    private func fileToOffer(for capture: Capture, sessionData: Data?) -> URL? {
        let format = settings.fileFormat.fitting(capture.pixelSize)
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
            throw CaptureError.failed(String(localized: .errorExportLocationMissing(folder: folder.lastPathComponent)))
        }
        let destination = FileNaming.uniqueURL(in: folder, name: suggestedName(for: capture)) { fileManager.fileExists(atPath: $0.path) }
        try write(capture, as: exportFormat(for: capture), to: destination)
        return destination
    }

    /// Asks where to save, then copies the capture there.
    func saveAs(_ capture: Capture) throws -> URL? {
        guard let destination = chooseDestination(for: capture) else { return nil }
        try put(capture, at: destination)
        return destination
    }

    /// Asks where to save; nil when that is called off.
    func chooseDestination(for capture: Capture, offeringProject: Bool = false) -> URL? {
        savePanel.chooseURL(suggestedName: suggestedName(for: capture), offeringProject: offeringProject)
    }

    /// Copies the capture to a place the Save panel gave, which has already
    /// asked whether to replace what is there.
    func put(_ capture: Capture, at destination: URL) throws {
        guard !fileManager.fileExists(atPath: destination.path) else { return try replace(destination, with: capture) }
        try write(capture, as: format(of: destination, for: capture), to: destination)
    }

    /// The capture's session file, written as `format`.
    private func write(_ capture: Capture, as format: ExportFormat?, to destination: URL) throws {
        try ExportFormat.export(capture.fileURL, scale: capture.scale, as: format, to: destination, fileManager: fileManager)
    }

    /// The format a screenshot's file name asks for; the export format when
    /// its extension is not one of ours.
    private func format(of url: URL, for capture: Capture) -> ExportFormat? {
        exportFormat(for: capture).map { ExportFormat(fileExtension: url.pathExtension) ?? $0 }
    }

    /// Replaces `destination` with the capture in one step. The file keeps
    /// its name and its format, as a document's Save does.
    private func replace(_ destination: URL, with capture: Capture) throws {
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString)-\(destination.lastPathComponent)", isDirectory: false)
        do {
            try write(capture, as: format(of: destination, for: capture), to: temp)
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
    /// the extension of the format it leaves the app in.
    func suggestedName(for capture: Capture) -> String {
        FileNaming.fileName(names.name(for: capture), scale: capture.scale, retinaSuffix: settings.retinaSuffix,
                            fileExtension: fileExtension(for: capture))
    }

    /// The name a file of this capture gets when it leaves the app (drag,
    /// clipboard): the name it was saved under if any, else its own, with that same extension.
    func exportName(for capture: Capture) -> String {
        guard let saved = capture.savedName else { return suggestedName(for: capture) }
        return FileNaming.name(saved, as: fileExtension(for: capture))
    }

    private func isUsableFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && fileManager.isWritableFile(atPath: url.path)
    }
}
