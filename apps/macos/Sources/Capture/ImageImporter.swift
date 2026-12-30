import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Brings an image file the user chose into the session folder, so the app
/// never works on (or deletes) the user's original.
enum ImageImporter {
    /// The file types Open… and Pin to the Screen… accept.
    static let contentTypes: [UTType] = [.png, .jpeg]

    /// Re-encodes `url` as a PNG in `store`, keeping its colour profile and
    /// reading its scale from the DPI (144 dpi is a 2x image).
    static func importImage(at url: URL, into store: CaptureStore, displayID: CGDirectDisplayID) throws -> Capture {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw CaptureError.failed(String(localized: .errorImageUnreadable(name: url.lastPathComponent)))
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let dpi = (properties?[kCGImagePropertyDPIWidth] as? Double) ?? 72
        let scale = ImageCodec.scale(dpi: dpi)
        let id = UUID()
        let destination = store.newFileURL(id: id)
        try ImageFileWriter.writePNG(image, scale: scale, to: destination)
        return Capture(id: id, fileURL: destination, pixelSize: CGSize(width: image.width, height: image.height), scale: scale,
                       kind: .imported, screenRect: nil, displayID: displayID, createdAt: Date(), savedURL: nil)
    }

    /// Whether `importImage(from:)` has something to open, told by the kinds
    /// of what is there without reading it.
    static func hasImage(on pasteboard: NSPasteboard) -> Bool {
        let types = [UTType.image.identifier]
        return pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: types])
            || NSImage.canInit(with: pasteboard)
    }

    /// The image on `pasteboard` (PNG, TIFF, or a copied image file), as a
    /// new session file; nil when there is no image. Its scale is its pixel
    /// size over its size in points.
    static func importImage(from pasteboard: NSPasteboard, into store: CaptureStore, displayID: CGDirectDisplayID) throws -> Capture? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first(where: { ExportFormat(fileExtension: $0.pathExtension) != nil || $0.pathExtension.lowercased() == "tiff" }) {
            return try importImage(at: url, into: store, displayID: displayID)
        }
        guard let image = NSImage(pasteboard: pasteboard),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = image.size.width > 0 ? ImageCodec.clampScale((CGFloat(cgImage.width) / image.size.width).rounded()) : 1
        let id = UUID()
        let destination = store.newFileURL(id: id)
        try ImageFileWriter.writePNG(cgImage, scale: scale, to: destination)
        return Capture(id: id, fileURL: destination, pixelSize: CGSize(width: cgImage.width, height: cgImage.height), scale: scale,
                       kind: .imported, screenRect: nil, displayID: displayID, createdAt: Date(), savedURL: nil)
    }

    /// The standard Open panel for PNG and JPEG. nil when cancelled.
    @MainActor
    static func chooseFile(prompt: String, also types: [UTType] = []) -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = contentTypes + types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = prompt
        ScreenPresence.activateApp()
        return panel.runModal() == .OK ? panel.url : nil
    }
}
