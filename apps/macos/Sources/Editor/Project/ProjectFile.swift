import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An editable screenshot on disk: the picture as captured, everything drawn
/// on it, and the pictures added to it. Unlike a saved image it holds the
/// original pixels, so what was blurred or blacked out can be uncovered.
struct ProjectFile: Codable, Equatable {
    static let fileExtension = "nbsproject"
    /// Declared in Info.plist (project.yml), so Finder opens it with the app.
    static let type = UTType(exportedAs: "com.roundbytes.notboringscreenshot.project", conformingTo: .data)
    static let currentVersion = 1

    var version = currentVersion
    /// Pixels per point of the capture.
    var scale: Double
    /// The core's document: annotations, canvas and background.
    var document: String
    /// The capture as taken, a PNG with its colour profile.
    var picture: Data
    /// Added image objects by id, as PNG.
    var added: [String: Data]
    /// The background picture the document names, by id, as PNG.
    var backgrounds: [String: Data]

    enum Failure: Error {
        case unreadable
        /// Written by a newer version of the app.
        case newer
    }

    static func isProject(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == fileExtension
    }

    init(editor: Editor, decoded: ImageCodec.Decoded) throws {
        let space = decoded.colorSpace
        func png(_ rgba: Data, _ width: Int, _ height: Int) throws -> Data {
            let data = NSMutableData()
            guard let image = ImageCodec.makeImage(rgba: rgba, width: width, height: height, colorSpace: space),
                  let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
                throw Failure.unreadable
            }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw Failure.unreadable }
            return data as Data
        }
        scale = Double(Float(decoded.scale))
        document = editor.documentJson()
        picture = try png(decoded.rgba, decoded.width, decoded.height)
        added = [:]
        for id in editor.imageIds() {
            guard let pixels = editor.imagePixels(id: id) else { continue }
            added[id] = try png(pixels.rgba, Int(pixels.width), Int(pixels.height))
        }
        backgrounds = [:]
        if case .image(let id)? = editor.stage().background?.fill, let pixels = editor.backgroundPixels(id: id) {
            backgrounds[id] = try png(pixels.rgba, Int(pixels.width), Int(pixels.height))
        }
    }

    // MARK: Disk

    func write(to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    static func read(_ url: URL) throws -> ProjectFile {
        struct Header: Decodable { let version: Int }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let decoder = PropertyListDecoder()
        guard try decoder.decode(Header.self, from: data).version <= currentVersion else { throw Failure.newer }
        return try decoder.decode(ProjectFile.self, from: data)
    }

    // MARK: Opening

    /// An editing session as the project was saved.
    func open() throws -> (editor: Editor, decoded: ImageCodec.Decoded) {
        let (base, space) = try Self.image(picture)
        guard let rgba = ImageCodec.premultiplied(base, in: space) else { throw Failure.unreadable }
        let decoded = ImageCodec.Decoded(rgba: rgba, width: base.width, height: base.height, colorSpace: space,
                                         scale: CGFloat(scale))
        let editor = try Editor(baseRgba: rgba, width: UInt32(base.width), height: UInt32(base.height), scale: Float(scale))
        try editor.loadDocument(json: document)
        for (id, data) in added {
            let pixels = try Self.pixels(data, in: space)
            try editor.setImagePixels(id: id, rgba: pixels.rgba, width: pixels.width, height: pixels.height)
        }
        for (id, data) in backgrounds {
            let pixels = try Self.pixels(data, in: space)
            try editor.setBackgroundImage(id: id, rgba: pixels.rgba, width: pixels.width, height: pixels.height)
        }
        return (editor, decoded)
    }

    /// The image in `data`, and the RGB space to read its pixels in.
    private static func image(_ data: Data) throws -> (CGImage, CGColorSpace) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw Failure.unreadable
        }
        let own = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        return (image, own ?? CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    private static func pixels(_ data: Data, in space: CGColorSpace) throws -> (rgba: Data, width: UInt32, height: UInt32) {
        let (image, _) = try image(data)
        guard let rgba = ImageCodec.premultiplied(image, in: space) else { throw Failure.unreadable }
        return (rgba, UInt32(image.width), UInt32(image.height))
    }
}
