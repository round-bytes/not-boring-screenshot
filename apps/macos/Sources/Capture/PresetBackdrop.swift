import CoreGraphics
import Foundation

/// The Background preset chosen for every screenshot (Settings ›
/// Screenshots), ready to be drawn behind one.
struct PresetBackdrop {
    enum Failure: Error { case unreadable }

    let background: FfiBackground
    /// The picture of an image fill, when there is one to read.
    var imageFile: URL?

    /// `captured` on the background, drawn by the core as the editor draws
    /// it, at the capture's own scale. An image fill whose picture cannot be
    /// read is left transparent, as in the editor.
    func applied(to captured: CapturedImage) throws -> CapturedImage {
        let source = captured.image
        let space = CapturePostProcessor.drawableSpace(source.colorSpace)
        guard let pixels = ImageCodec.premultiplied(source, in: space) else { throw Failure.unreadable }
        let editor = try Editor(baseRgba: pixels, width: UInt32(source.width), height: UInt32(source.height),
                                scale: Float(ImageCodec.clampScale(captured.scale)))
        var background = background
        if case .image(let id) = background.fill {
            if let imageFile, let picture = BackgroundImageLoader.pixels(at: imageFile, maxSide: BackgroundStore.maxImageSide,
                                                                         space: space) {
                try editor.setBackgroundImage(id: id, rgba: picture.data, width: UInt32(picture.width),
                                              height: UInt32(picture.height))
            } else {
                background.fill = .transparent
            }
        }
        _ = editor.setBackground(background: background)
        let size = editor.finalSize()
        let (width, height) = (Int(size.width), Int(size.height))
        var data = Data(count: width * height * 4)
        try editor.renderFinal(out: &data)
        guard let image = ImageCodec.makeImage(rgba: data, width: width, height: height, colorSpace: space) else {
            throw Failure.unreadable
        }
        return CapturedImage(image: image, scale: captured.scale)
    }
}
