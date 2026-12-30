import AppKit
import ImageIO

/// The Add Screenshot menu (the top bar's button and ⇧⌘I): the session's
/// other captures, newest first, each with a small thumbnail and its time,
/// then "From File…". What is chosen becomes an image object right of the
/// canvas.
@MainActor
enum AddScreenshot {
    /// At most this many captures are listed.
    static let maxListed = 8
    /// The longest side an added image may have, in pixels (the core's
    /// limit).
    nonisolated static let maxSide = 8192
    /// The most image objects one screenshot holds (the core's limit).
    nonisolated static let maxImages = 12
    /// "From File…" accepts these.
    static let fileTypes = ImageImporter.contentTypes

    /// The captures the menu lists: `captures` (oldest first, as the
    /// session keeps them) without `current` and without those whose file
    /// is gone, newest first, at most `maxListed`.
    static func listed(_ captures: [Capture], excluding current: UUID,
                       fileExists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [Capture] {
        var seen = Set<UUID>()
        var result: [Capture] = []
        for capture in captures.reversed() where capture.id != current && !seen.contains(capture.id) {
            seen.insert(capture.id)
            guard fileExists(capture.fileURL) else { continue }
            result.append(capture)
            if result.count == maxListed { break }
        }
        return result
    }

    /// The menu item's title: the capture's time, with the day when it is
    /// not today.
    static func title(for capture: Capture, now: Date = Date(), calendar: Calendar = .current) -> String {
        let today = calendar.isDate(capture.createdAt, inSameDayAs: now)
        return capture.createdAt.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
    }

    /// One item per capture in `captures`, its thumbnail and time, sending
    /// `chooseCapture` with the capture's id as the represented object;
    /// then "From File…", sending `chooseFile`. Without captures, only
    /// "From File…".
    static func menu(for captures: [Capture], thumbnail: (Capture) -> NSImage?, target: AnyObject,
                     chooseCapture: Selector, chooseFile: Selector) -> NSMenu {
        let menu = NSMenu(title: String(localized: .editorAddScreenshot))
        menu.autoenablesItems = false
        for capture in captures {
            let item = NSMenuItem(title: title(for: capture), action: chooseCapture, keyEquivalent: "")
            item.target = target
            item.representedObject = capture.id
            item.image = thumbnail(capture)
            if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
            item.setAccessibilityLabel(String(localized: .editorScreenshotFrom(name: title(for: capture))))
            menu.addItem(item)
        }
        if !captures.isEmpty { menu.addItem(.separator()) }
        let file = NSMenuItem(title: String(localized: .editorFromFile), action: chooseFile, keyEquivalent: "")
        file.target = target
        menu.addItem(file)
        return menu
    }

    /// A small copy of the image at `url`, its longer side `side` points,
    /// made with the thumbnail API (the file is not decoded whole).
    static func thumbnail(at url: URL, side: CGFloat, scale: CGFloat = 2) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((side * scale).rounded(.up)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0 else { return nil }
        let fit = side / CGFloat(max(image.width, image.height))
        return NSImage(cgImage: image, size: NSSize(width: (CGFloat(image.width) * fit).rounded(),
                                                    height: (CGFloat(image.height) * fit).rounded()))
    }
}

/// An added image's pixels, read from its file.
enum AddedImageLoader {
    struct Pixels {
        let data: Data
        let width: Int
        let height: Int
        /// Pixels per point.
        let scale: CGFloat
    }

    enum Failure: Error, Equatable {
        case unreadable
        /// Over `AddScreenshot.maxSide` pixels a side: refused before it is
        /// decoded.
        case tooLarge
    }

    /// Premultiplied RGBA8 of the image at `url`, at its full size, drawn
    /// into `space` (the capture's own colour space, so both show alike).
    /// `scale` is the capture's; nil reads it from the file's DPI.
    static func pixels(at url: URL, space: CGColorSpace, scale: CGFloat?) -> Result<Pixels, Failure> {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else {
            return .failure(.unreadable)
        }
        guard width <= AddScreenshot.maxSide, height <= AddScreenshot.maxSide else { return .failure(.tooLarge) }
        guard let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              image.width == width, image.height == height else { return .failure(.unreadable) }
        let dpi = (properties[kCGImagePropertyDPIWidth] as? Double) ?? 72
        return drawn(image, space: space, scale: ImageCodec.clampScale(scale ?? ImageCodec.scale(dpi: dpi)))
    }

    /// A capture's own document as Save would write it now (its crop,
    /// redactions and annotations), drawn into `space`. Not read from its
    /// file, which may be older than the last edit.
    static func pixels(of session: EditorRegistry.Entry, space: CGColorSpace, scale: CGFloat) -> Result<Pixels, Failure> {
        let size = session.editor.finalSize()
        let (width, height) = (Int(size.width), Int(size.height))
        guard width > 0, height > 0 else { return .failure(.unreadable) }
        guard width <= AddScreenshot.maxSide, height <= AddScreenshot.maxSide else { return .failure(.tooLarge) }
        var data = Data(count: width * height * 4)
        guard (try? session.editor.renderFinal(out: &data)) != nil,
              let image = ImageCodec.makeImage(rgba: data, width: width, height: height, colorSpace: session.decoded.colorSpace) else {
            return .failure(.unreadable)
        }
        return drawn(image, space: space, scale: ImageCodec.clampScale(scale))
    }

    private static func drawn(_ image: CGImage, space: CGColorSpace, scale: CGFloat) -> Result<Pixels, Failure> {
        let (width, height) = (image.width, image.height)
        let drawSpace = space.model == .rgb ? space : CGColorSpace(name: CGColorSpace.sRGB)!
        var data = Data(count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: drawSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return .failure(.unreadable) }
        return .success(Pixels(data: data, width: width, height: height, scale: scale))
    }
}
