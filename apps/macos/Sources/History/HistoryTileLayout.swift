import CoreGraphics

/// How the history shows a capture in a tile: filling it, from the capture's
/// middle.
enum HistoryTileLayout {
    /// The part of a capture that shows in a tile of `tile`'s size, and how
    /// large it is there.
    static func shown(of pointSize: CGSize, in tile: CGSize) -> (part: CGRect, zoom: CGFloat) {
        guard pointSize.width > 0, pointSize.height > 0, tile.width > 0, tile.height > 0 else { return (CGRect(origin: .zero, size: pointSize), 1) }
        let zoom = max(tile.width / pointSize.width, tile.height / pointSize.height)
        let size = CGSize(width: min(tile.width / zoom, pointSize.width), height: min(tile.height / zoom, pointSize.height))
        return (CGRect(x: (pointSize.width - size.width) / 2, y: (pointSize.height - size.height) / 2, width: size.width, height: size.height), zoom)
    }
}
