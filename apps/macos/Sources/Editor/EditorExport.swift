import AppKit

/// The flattened result of an editor session.
enum EditorExport {
    /// Renders base plus annotations plus crop at full resolution and
    /// writes it as a PNG in the original colour space and scale, replacing
    /// `url` atomically. Only pixels, the colour profile and the DPI are
    /// written. Blocking: call it off the main thread.
    static func flatten(editor: Editor, decoded: ImageCodec.Decoded, to url: URL) throws {
        let size = editor.finalSize()
        let (width, height) = (Int(size.width), Int(size.height))
        var data = Data(count: width * height * 4)
        try editor.renderFinal(out: &data)
        let fm = FileManager.default
        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString)-\(url.lastPathComponent)", isDirectory: false)
        do {
            try ImageCodec.encodePNG(rgba: data, width: width, height: height, colorSpace: decoded.colorSpace,
                                     scale: decoded.scale, to: temp)
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: url)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }
}

/// The ten preset annotation colours.
enum EditorPalette {
    struct Preset: Equatable {
        let name: String
        let hex: UInt32
        var alpha: UInt8 = 255

        var ffi: FfiColor {
            FfiColor(r: UInt8((hex >> 16) & 0xFF), g: UInt8((hex >> 8) & 0xFF), b: UInt8(hex & 0xFF), a: alpha)
        }

        var color: NSColor { EditorPalette.color(ffi) }
    }

    static let presets: [Preset] = [
        Preset(name: String(localized: .colorRed), hex: 0xF23D3D),
        Preset(name: String(localized: .colorOrange), hex: 0xFF8A1F),
        Preset(name: String(localized: .colorYellow), hex: 0xFFD21F),
        Preset(name: String(localized: .colorGreen), hex: 0x2FBF71),
        Preset(name: String(localized: .colorTeal), hex: 0x17B5C4),
        Preset(name: String(localized: .colorBlue), hex: 0x1E88FF),
        Preset(name: String(localized: .colorPurple), hex: 0x8E5CF7),
        Preset(name: String(localized: .colorPink), hex: 0xFF4FA3),
        Preset(name: String(localized: .colorBlack), hex: 0x1A1A1A),
        Preset(name: String(localized: .colorWhite), hex: 0xFFFFFF),
    ]

    /// The preset's name, or the colour's hex code ("#12AB34").
    static func name(for c: FfiColor) -> String {
        if let preset = presets.first(where: { $0.ffi == c }) { return preset.name }
        return String(format: "#%02X%02X%02X", c.r, c.g, c.b)
    }

    static func color(_ c: FfiColor) -> NSColor {
        NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: CGFloat(c.a) / 255)
    }

    static func ffi(_ color: NSColor) -> FfiColor {
        let c = color.usingColorSpace(.sRGB) ?? NSColor.red
        func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        return FfiColor(r: byte(c.redComponent), g: byte(c.greenComponent), b: byte(c.blueComponent), a: 255)
    }
}
