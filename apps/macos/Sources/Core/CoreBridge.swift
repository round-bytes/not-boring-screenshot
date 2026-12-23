import AppKit
import CoreText
import Foundation

/// The one Swift entry point to the Rust core. Everything else in the app talks
/// to the core through here, so the generated bindings stay an implementation
/// detail.
enum CoreBridge {
    /// The core library's version, read from Rust.
    static var version: String { coreVersion() }

    /// The font the core renders text with, built from the bytes the core
    /// bundles so in-place editing matches the rendered result exactly.
    private static let defaultFontDescriptor: CTFontDescriptor? =
        CTFontManagerCreateFontDescriptorFromData(defaultFontData() as CFData)

    /// The core's text font at `size` points; the system font if the bundled
    /// font could not be read.
    static func defaultFont(size: CGFloat) -> NSFont {
        guard let descriptor = defaultFontDescriptor else {
            return .systemFont(ofSize: size, weight: .semibold)
        }
        return CTFontCreateWithFontDescriptor(descriptor, size, nil) as NSFont
    }
}

extension Editor {
    /// Fills `out` (`outWidth × outHeight × 4` bytes, premultiplied RGBA) in
    /// place with annotations and editor chrome. Throws, writing nothing, when
    /// the size is wrong.
    func renderOverlay(viewport: FfiViewport, out: inout Data) throws {
        try editorRenderOverlay(editor: self, viewport: viewport, out: &out)
    }

    /// Fills `out` (`finalSize()` pixels) in place with the flattened image.
    func renderFinal(out: inout Data) throws {
        try editorRenderFinal(editor: self, out: &out)
    }
}
