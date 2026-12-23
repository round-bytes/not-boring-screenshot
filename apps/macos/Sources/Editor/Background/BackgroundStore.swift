import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A background saved under a name. Stored as the core's JSON for the
/// background, which is checked again when it is read back.
struct BackgroundPreset: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var background: FfiBackground

    init(id: UUID = UUID(), name: String, background: FfiBackground) {
        self.id = id
        self.name = name
        self.background = background
    }

    private enum CodingKeys: String, CodingKey { case id, name, background }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        guard let name = BackgroundStore.cleanName(try c.decode(String.self, forKey: .name)) else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: c, debugDescription: "not a preset name")
        }
        self.name = name
        guard let background = backgroundFromJson(json: try c.decode(String.self, forKey: .background)) else {
            throw DecodingError.dataCorruptedError(forKey: .background, in: c, debugDescription: "not a valid background")
        }
        self.background = background
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(backgroundToJson(background: background), forKey: .background)
    }
}

/// A picture the Wallpapers section offers: the desktop picture, or an
/// image the user added.
struct BackgroundWallpaper: Equatable {
    /// The `FfiFill.image` id: "desktop", or the added file's name.
    let id: String
    let name: String
    let thumbnail: NSImage
    /// Added images can be removed; the desktop picture cannot.
    let removable: Bool
}

/// The Background panel's saved state: presets and the background last
/// used (in the settings, as JSON checked when read), and the images added
/// for backgrounds (copied into a folder of their own).
@MainActor
final class BackgroundStore {
    nonisolated static let maxPresets = 50
    nonisolated static let maxNameLength = 64
    nonisolated static let maxImages = 24
    /// Added images are reduced to this many pixels on the longer side.
    nonisolated static let maxImageSide = 3840
    /// A file larger than this is not opened.
    nonisolated static let maxFileBytes = 256 * 1024 * 1024
    /// An image claiming more pixels than this a side is not decoded.
    nonisolated static let maxSourceSide = 32_768

    enum StoreError: LocalizedError, Equatable {
        case notAnImage, tooManyImages, tooManyPresets, badName, noFolder, unwritable

        var errorDescription: String? {
            switch self {
            case .notAnImage: "The file is not a PNG or JPEG image that can be read."
            case .tooManyImages: "There are already \(BackgroundStore.maxImages) background images. Remove one first."
            case .tooManyPresets: "There are already \(BackgroundStore.maxPresets) presets. Delete one first."
            case .badName: "A preset needs a name of up to \(BackgroundStore.maxNameLength) characters."
            case .noFolder: "Background images cannot be added here."
            case .unwritable: "The image could not be copied."
            }
        }
    }

    /// Where added images are kept; nil keeps none (tests).
    let directory: URL?
    private let settings: AppSettings?
    private var memoryPresets: [BackgroundPreset] = []
    private var memoryLastUsed: FfiBackground?
    private var cachedPresets: (data: Data?, presets: [BackgroundPreset])?

    init(directory: URL?, settings: AppSettings?) {
        self.directory = directory
        self.settings = settings
    }

    /// Application Support/com.roundbytes.notboringscreenshot/Backgrounds.
    static var defaultDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support
            .appendingPathComponent("com.roundbytes.notboringscreenshot", isDirectory: true)
            .appendingPathComponent("Backgrounds", isDirectory: true)
    }

    // MARK: Presets

    /// The saved presets, in the order they were saved. A stored entry that
    /// fails the checks is left out.
    var presets: [BackgroundPreset] {
        guard let settings else { return memoryPresets }
        let data = settings.backgroundPresets
        if let cachedPresets, cachedPresets.data == data { return cachedPresets.presets }
        let decoded = data.flatMap { try? JSONDecoder().decode([Lossy<BackgroundPreset>].self, from: $0) }
        let presets = Array((decoded ?? []).compactMap(\.value).prefix(Self.maxPresets))
        cachedPresets = (data, presets)
        return presets
    }

    func savePreset(named name: String, _ background: FfiBackground) throws {
        guard let clean = Self.cleanName(name), backgroundFromJson(json: backgroundToJson(background: background)) != nil else {
            throw StoreError.badName
        }
        var list = presets
        guard list.count < Self.maxPresets else { throw StoreError.tooManyPresets }
        list.append(BackgroundPreset(name: clean, background: background))
        store(list)
    }

    func deletePreset(_ id: UUID) {
        store(presets.filter { $0.id != id })
    }

    private func store(_ list: [BackgroundPreset]) {
        guard let settings else {
            memoryPresets = list
            return
        }
        settings.backgroundPresets = try? JSONEncoder().encode(list)
    }

    /// A name trimmed, non-empty and at most `maxNameLength` characters.
    nonisolated static func cleanName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxNameLength, !trimmed.contains(where: \.isNewline) else { return nil }
        return trimmed
    }

    // MARK: Last used

    /// The background applied last, in any editor: what the panel applies
    /// when it opens on a capture with none.
    var lastUsed: FfiBackground? {
        get {
            guard let settings else { return memoryLastUsed }
            return settings.backgroundLastUsed.flatMap { backgroundFromJson(json: $0) }
        }
        set {
            guard let settings else {
                memoryLastUsed = newValue
                return
            }
            let json = newValue.map { backgroundToJson(background: $0) }
            if settings.backgroundLastUsed != json { settings.backgroundLastUsed = json }
        }
    }

    // MARK: Added images

    /// The images added, oldest first: the folder's PNG and JPEG files with
    /// the names this store gives.
    var addedImages: [URL] {
        guard let directory,
              let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey],
                                                                      options: [.skipsHiddenFiles]) else { return [] }
        let ours = urls.filter { Self.isStoredName($0.lastPathComponent) }
        func created(_ url: URL) -> Date {
            (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        }
        return ours.sorted { (created($0), $0.lastPathComponent) < (created($1), $1.lastPathComponent) }
    }

    /// The added image named `id`, if there is one.
    func url(forImage id: String) -> URL? {
        guard Self.isStoredName(id), let directory else { return nil }
        let url = directory.appendingPathComponent(id, isDirectory: false)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Copies the image at `url` into the folder, reduced to `maxImageSide`.
    /// Only a PNG or JPEG file, judged by its content, is taken.
    @discardableResult
    func addImage(from url: URL) throws -> URL {
        guard let directory else { throw StoreError.noFolder }
        guard addedImages.count < Self.maxImages else { throw StoreError.tooManyImages }
        guard let (image, type) = BackgroundImageLoader.reduced(at: url, maxSide: Self.maxImageSide, only: [.png, .jpeg]) else {
            throw StoreError.notAnImage
        }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let ext = type == .jpeg ? "jpg" : "png"
        let destination = directory.appendingPathComponent("\(UUID().uuidString).\(ext)", isDirectory: false)
        let temp = directory.appendingPathComponent(".\(UUID().uuidString).\(ext)", isDirectory: false)
        guard let writer = CGImageDestinationCreateWithURL(temp as CFURL, type.identifier as CFString, 1, nil) else {
            throw StoreError.unwritable
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else {
            try? FileManager.default.removeItem(at: temp)
            throw StoreError.unwritable
        }
        do {
            try FileManager.default.moveItem(at: temp, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw StoreError.unwritable
        }
        return destination
    }

    func removeImage(_ url: URL) {
        guard let directory, Self.isStoredName(url.lastPathComponent),
              url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// "<UUID>.png" or "<UUID>.jpg": the only names this store writes, and
    /// valid image ids for the core.
    nonisolated static func isStoredName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, ["png", "jpg"].contains(parts[1]) else { return false }
        return UUID(uuidString: String(parts[0])) != nil
    }
}

/// A value that decodes to nil instead of failing the list it is in.
private struct Lossy<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

/// Reading pictures for backgrounds: by content, dimensions first, reduced
/// with the thumbnail API so a huge file is never decoded whole.
enum BackgroundImageLoader {
    /// The image at `url` with its longer side at most `maxSide`, and its
    /// type; nil when it is not an image of one of the types `only` lists
    /// (any type when empty), has no size, or is too large to open.
    static func reduced(at url: URL, maxSide: Int, only types: [UTType] = []) -> (CGImage, UTType)? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0,
              size <= BackgroundStore.maxFileBytes,
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source) as String?, let type = UTType(identifier),
              types.isEmpty || types.contains(type),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= BackgroundStore.maxSourceSide, height <= BackgroundStore.maxSourceSide else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), maxSide),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0 else { return nil }
        return (image, type)
    }

    /// Premultiplied RGBA8 pixels of the picture at `url` in `space`, the
    /// longer side at most `maxSide`: what the core takes for an image fill.
    static func pixels(at url: URL, maxSide: Int, space: CGColorSpace) -> (data: Data, width: Int, height: Int)? {
        guard let (image, _) = reduced(at: url, maxSide: maxSide) else { return nil }
        let (width, height) = (image.width, image.height)
        let drawSpace = space.model == .rgb ? space : CGColorSpace(name: CGColorSpace.sRGB)!
        var data = Data(count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: drawSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (data, width, height) : nil
    }

    /// A small copy for a swatch, `side` pixels on the longer side.
    static func thumbnail(at url: URL, side: Int) -> NSImage? {
        guard let (image, _) = reduced(at: url, maxSide: side) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
