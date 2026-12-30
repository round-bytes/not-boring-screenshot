import AppKit
import CryptoKit

/// What the pointer looked like: an arrow, a hand, a text beam.
struct PointerShape: Codable, Equatable {
    /// The picture as a PNG, sharp at any size the pointer is drawn at.
    let picture: Data
    /// In points; `hotX` and `hotY` from the upper left corner.
    let width: Double, height: Double, hotX: Double, hotY: Double

    /// From when on the pointer looked like the shape at `index`.
    struct Change: Codable, Equatable {
        var time: Double
        var index: Int
    }

    /// The most pixels for each point that are kept.
    private static let sharpest = 6.0

    @MainActor
    init?(_ cursor: NSCursor) {
        let size = cursor.image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let bitmaps = cursor.image.representations.compactMap { $0 as? NSBitmapImageRep }.filter { Double($0.pixelsWide) <= size.width * Self.sharpest }
        let best = bitmaps.max { $0.pixelsWide < $1.pixelsWide }
        let drawn = best ?? cursor.image.cgImage(forProposedRect: nil, context: nil, hints: nil).map { NSBitmapImageRep(cgImage: $0) }
        guard let data = drawn?.representation(using: .png, properties: [:]) else { return nil }
        self.init(picture: data, width: size.width, height: size.height, hotX: cursor.hotSpot.x, hotY: cursor.hotSpot.y)
    }

    init(picture: Data, width: Double, height: Double, hotX: Double, hotY: Double) {
        (self.picture, self.width, self.height, self.hotX, self.hotY) = (picture, width, height, hotX, hotY)
    }

    /// Drawn at `scale` pixels for each of its points.
    func image(scale: CGFloat) -> PointerImage? {
        guard let bitmap = NSBitmapImageRep(data: picture), let image = bitmap.cgImage, width > 0, height > 0 else { return nil }
        let drawn = CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: width * scale / CGFloat(image.width), y: height * scale / CGFloat(image.height)))
        return PointerImage(image: drawn, hotSpot: CGPoint(x: hotX * scale, y: hotY * scale))
    }
}

/// Watches what the pointer looks like, whichever app sets it.
@MainActor
final class PointerShapes {
    private let current: () -> NSCursor?
    private var last: (key: Data, shape: PointerShape)?

    /// macOS may stop telling one day; the pointer is drawn as an arrow then.
    init(_ current: @escaping () -> NSCursor? = { NSCursor.currentSystem }) { self.current = current }

    /// The shape now; nil when nobody knows. The picture is only made when
    /// the pointer changed.
    func now() -> PointerShape? {
        guard let cursor = current() else { return nil }
        let small = cursor.image.representations.compactMap { $0 as? NSBitmapImageRep }.min { $0.pixelsWide < $1.pixelsWide }
        var hash = SHA256()
        if let small, let bytes = small.bitmapData { hash.update(bufferPointer: UnsafeRawBufferPointer(start: bytes, count: small.bytesPerPlane)) }
        hash.update(data: Data("\(cursor.image.size) \(cursor.hotSpot)".utf8))
        let key = Data(hash.finalize())
        if small != nil, let last, last.key == key { return last.shape }
        guard let shape = PointerShape(cursor) else { return nil }
        last = (key, shape)
        return shape
    }
}
