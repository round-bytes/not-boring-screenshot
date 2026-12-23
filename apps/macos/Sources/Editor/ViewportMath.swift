import CoreGraphics

/// Conversion between the canvas view (points, flipped: top-left origin)
/// and image pixels, plus zoom and pan. The content is the rectangle the
/// view shows, in the capture's pixels: the capture, or the stage's frame,
/// whose origin may be negative.
struct ViewportMath: Equatable {
    var content: CGRect          // pixels
    var scale: CGFloat           // capture scale
    var viewSize: CGSize         // points
    var zoom: CGFloat            // view points per image pixel
    var offset: CGPoint          // image-pixel coordinate at the view's top-left

    static let minZoom: CGFloat = 0.05
    static let maxZoom: CGFloat = 8
    /// How much of the content, in view points, panning always leaves visible.
    static let minVisible: CGFloat = 40

    /// The content's size.
    var imageSize: CGSize { content.size }

    /// The whole content centred inside `padding`, never above 100% (one
    /// image pixel per 1/scale points).
    static func fit(content: CGRect, scale: CGFloat, viewSize: CGSize, padding: CGFloat = 24) -> ViewportMath {
        let s = max(scale, 1)
        let availableW = max(viewSize.width - 2 * padding, 1)
        let availableH = max(viewSize.height - 2 * padding, 1)
        var zoom = 1 / s
        if content.width > 0, content.height > 0 {
            zoom = min(zoom, availableW / content.width, availableH / content.height)
        }
        zoom = min(max(zoom, minZoom), maxZoom)
        var vm = ViewportMath(content: content, scale: s, viewSize: viewSize, zoom: zoom, offset: .zero)
        vm.center()
        return vm
    }

    /// `fit` for content that is an image at the origin.
    static func fit(imageSize: CGSize, scale: CGFloat, viewSize: CGSize, padding: CGFloat = 24) -> ViewportMath {
        fit(content: CGRect(origin: .zero, size: imageSize), scale: scale, viewSize: viewSize, padding: padding)
    }

    /// The zoom at which one image pixel is one backing pixel of a display
    /// with the capture's scale ("100%").
    var actualSizeZoom: CGFloat { 1 / max(scale, 1) }

    func imagePoint(fromView p: CGPoint) -> CGPoint {
        CGPoint(x: offset.x + p.x / zoom, y: offset.y + p.y / zoom)
    }

    func viewRect(fromImage r: CGRect) -> CGRect {
        CGRect(x: (r.minX - offset.x) * zoom, y: (r.minY - offset.y) * zoom, width: r.width * zoom, height: r.height * zoom)
    }

    /// The part of the content the view shows, clamped to the content.
    var visibleImageRect: CGRect {
        let view = CGRect(x: offset.x, y: offset.y, width: viewSize.width / zoom, height: viewSize.height / zoom)
        let r = view.intersection(content)
        return r.isNull ? .zero : r
    }

    /// Where the overlay goes and what it shows.
    struct OverlayArea: Equatable {
        /// View points.
        var frame: CGRect
        /// The same area in the capture's pixels.
        var source: CGRect
        /// Backing pixels.
        var width: Int, height: Int
    }

    /// The overlay over the visible content; with `wholeView` it reaches on
    /// to the view's edges, so a selection's handles are whole wherever the
    /// object lies. The pixels over the content are the same either way:
    /// the area grows by whole backing pixels.
    func overlayArea(wholeView: Bool, backingScale: CGFloat) -> OverlayArea {
        let visible = visibleImageRect
        var area = OverlayArea(frame: viewRect(fromImage: visible), source: visible, width: 0, height: 0)
        area.width = Int((area.frame.width * backingScale).rounded())
        area.height = Int((area.frame.height * backingScale).rounded())
        guard wholeView, area.width > 0, area.height > 0 else { return area }
        // One backing pixel, in view points and in the capture's pixels.
        let point = CGSize(width: area.frame.width / CGFloat(area.width), height: area.frame.height / CGFloat(area.height))
        let pixel = CGSize(width: visible.width / CGFloat(area.width), height: visible.height / CGFloat(area.height))
        func spare(_ room: CGFloat, _ side: CGFloat) -> CGFloat { max((room / side + 0.001).rounded(.down), 0) }
        let left = spare(area.frame.minX, point.width), right = spare(viewSize.width - area.frame.maxX, point.width)
        let top = spare(area.frame.minY, point.height), bottom = spare(viewSize.height - area.frame.maxY, point.height)
        func grown(_ r: CGRect, _ unit: CGSize) -> CGRect {
            CGRect(x: r.minX - left * unit.width, y: r.minY - top * unit.height,
                   width: r.width + (left + right) * unit.width, height: r.height + (top + bottom) * unit.height)
        }
        area.frame = grown(area.frame, point)
        area.source = grown(area.source, pixel)
        area.width += Int(left + right)
        area.height += Int(top + bottom)
        return area
    }

    /// Zooms by `factor`, clamped, keeping the image point under `viewPoint`
    /// where it is.
    mutating func zoom(by factor: CGFloat, around viewPoint: CGPoint) {
        guard factor.isFinite, factor > 0 else { return }
        setZoom(zoom * factor, around: viewPoint)
    }

    mutating func setZoom(_ newZoom: CGFloat, around viewPoint: CGPoint) {
        let anchor = imagePoint(fromView: viewPoint)
        zoom = min(max(newZoom, Self.minZoom), Self.maxZoom)
        offset = CGPoint(x: anchor.x - viewPoint.x / zoom, y: anchor.y - viewPoint.y / zoom)
        clampOffset()
    }

    /// Moves the content by `delta` view points, keeping at least 40 points
    /// of it in view.
    mutating func pan(byView delta: CGSize) {
        offset.x -= delta.width / zoom
        offset.y -= delta.height / zoom
        clampOffset()
    }

    /// Keeps the content under the same view point after the view resizes.
    mutating func resize(to size: CGSize) {
        viewSize = size
        clampOffset()
    }

    /// The content became `rect` (the stage grew or shrank): the capture
    /// stays where it is on screen, at the same zoom.
    mutating func setContent(_ rect: CGRect) {
        content = rect
        clampOffset()
    }

    /// Centres the content in the view at the current zoom.
    mutating func center() {
        offset = CGPoint(x: content.midX - viewSize.width / zoom / 2,
                         y: content.midY - viewSize.height / zoom / 2)
    }

    private mutating func clampOffset() {
        let keep = Self.minVisible / zoom
        let minX = content.minX - (viewSize.width / zoom - keep)
        let maxX = content.maxX - keep
        let minY = content.minY - (viewSize.height / zoom - keep)
        let maxY = content.maxY - keep
        if minX <= maxX { offset.x = min(max(offset.x, minX), maxX) }
        if minY <= maxY { offset.y = min(max(offset.y, minY), maxY) }
    }
}
