import CoreImage
import CoreImage.CIFilterBuiltins

/// One picture of a styled recording.
struct StyledFrame {
    let style: VideoStyle
    let source: CGSize
    let canvas: CGSize
    private let frame: CGRect
    private let plan: ZoomPlan
    private let clicks: [ClickTrack.Click]
    /// The backdrop and the shadow, the same in every picture.
    private let under: CIImage
    private let mask: CIImage?
    /// What the pointer looks like when the track does not say.
    private let arrow: PointerImage?
    private let shapes: [PointerImage?]
    private let looks: [PointerShape.Change]
    private let path: PointerPath
    /// The longest the drawn pointer's way is evened out over.
    private static let steadiest = 0.3

    private static let ringLasts = 0.45, step = 1.0 / 60

    init(style: VideoStyle, source: CGSize, track: ClickTrack, pointer: PointerImage? = nil, shapes: [PointerImage?] = []) {
        arrow = style.drawsPointer ? pointer : nil
        self.shapes = style.drawsPointer ? shapes : []
        looks = track.looks
        path = PointerPath(samples: track.pointer)
        self.style = style
        self.source = source
        canvas = style.canvas(for: source)
        frame = style.frame(of: source, on: canvas)
        plan = ZoomPlan(parts: style.zooms(for: track), track: track, follows: style.followsPointer)
        clicks = style.showsClicks ? track.clicks : []

        let whole = CGRect(origin: .zero, size: canvas)
        var under = CIImage(color: .black).cropped(to: whole)
        var mask: CIImage?
        if style.backdrop != .none {
            let colors = style.backdrop.colors
            let gradient = CIFilter.linearGradient()
            gradient.point0 = CGPoint(x: 0, y: canvas.height)
            gradient.point1 = CGPoint(x: canvas.width, y: 0)
            gradient.color0 = CIColor(red: colors.from.0, green: colors.from.1, blue: colors.from.2)
            gradient.color1 = CIColor(red: colors.to.0, green: colors.to.1, blue: colors.to.2)
            under = gradient.outputImage?.cropped(to: whole) ?? under

            let radius = style.roundsCorners ? (min(frame.width, frame.height) * 0.03).rounded() : 0
            if style.castsShadow && frame != whole {
                let drop = (min(canvas.width, canvas.height) * 0.015).rounded()
                let shadow = Self.rounded(frame.offsetBy(dx: 0, dy: -drop), radius: radius, color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.45))
                under = shadow.applyingGaussianBlur(sigma: drop * 1.5).cropped(to: whole).composited(over: under)
            }
            if radius > 0 { mask = Self.rounded(frame, radius: radius, color: .white) }
        }
        self.under = under
        self.mask = mask
    }

    private static func rounded(_ rect: CGRect, radius: CGFloat, color: CIColor) -> CIImage {
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = rect
        shape.radius = Float(radius)
        shape.color = color
        return shape.outputImage ?? CIImage(color: color).cropped(to: rect)
    }

    /// The picture at `time`, from the recording's own `picture`.
    func render(_ picture: CIImage, at time: Double) -> CIImage {
        var image = picture.transformed(by: CGAffineTransform(translationX: -picture.extent.minX, y: -picture.extent.minY))
        for click in clicks { image = ring(for: click, at: time, over: image) }
        image = pointed(image, at: time)
        image = zoomed(image, at: time)
        image = image.transformed(by: CGAffineTransform(scaleX: frame.width / source.width, y: frame.height / source.height))
            .transformed(by: CGAffineTransform(translationX: frame.minX, y: frame.minY))
        let whole = CGRect(origin: .zero, size: canvas)
        if let mask {
            let blend = CIFilter.blendWithAlphaMask()
            blend.inputImage = image
            blend.backgroundImage = under
            blend.maskImage = mask
            return (blend.outputImage ?? image).cropped(to: whole)
        }
        return image.composited(over: under).cropped(to: whole)
    }

    private func look(at time: Double) -> PointerImage? {
        guard !shapes.isEmpty else { return arrow }
        var low = 0, high = looks.count
        while low < high {
            let middle = (low + high) / 2
            if looks[middle].time <= time { low = middle + 1 } else { high = middle }
        }
        // Before the first one it looked as it did then.
        guard let look = looks.indices.contains(low - 1) ? looks[low - 1] : looks.first, shapes.indices.contains(look.index) else { return arrow }
        return shapes[look.index] ?? arrow
    }

    private func pointed(_ image: CIImage, at time: Double) -> CIImage {
        guard let arrow = look(at: time), let at = path.position(at: time, window: style.pointerSmoothing * Self.steadiest),
              (0...1).contains(at.x), (0...1).contains(at.y) else { return image }
        let size = arrow.image.extent.size
        let x = at.x * source.width - arrow.hotSpot.x, y = at.y * source.height - (size.height - arrow.hotSpot.y)
        return arrow.image.transformed(by: CGAffineTransform(translationX: x - arrow.image.extent.minX, y: y - arrow.image.extent.minY))
            .composited(over: image).cropped(to: image.extent)
    }

    private func zoomed(_ image: CIImage, at time: Double) -> CIImage {
        let now = view(at: time)
        guard now.scale > 1.001 else { return image }
        let crop = ZoomPlan.crop(scale: now.scale, focus: now.focus)
        let bounds = CGRect(origin: .zero, size: source)
        var zoomed = image
            .transformed(by: CGAffineTransform(translationX: -crop.minX * source.width, y: -crop.minY * source.height))
            .transformed(by: CGAffineTransform(scaleX: now.scale, y: now.scale))
        guard style.motionBlur > 0 else { return zoomed.cropped(to: bounds) }
        // As much as it moved since the picture before.
        let before = view(at: time - Self.step), was = ZoomPlan.crop(scale: before.scale, focus: before.focus)
        let dx = (crop.midX - was.midX) * source.width * now.scale, dy = (crop.midY - was.midY) * source.height * now.scale
        let pan = hypot(dx, dy) * style.motionBlur, push = abs(now.scale - before.scale) / now.scale * source.width * style.motionBlur
        if pan > 1 {
            let blur = CIFilter.motionBlur()
            blur.inputImage = zoomed.clampedToExtent()
            blur.radius = Float(pan / 2)
            blur.angle = Float(atan2(dy, dx))
            zoomed = blur.outputImage ?? zoomed
        }
        if push > 1 {
            let blur = CIFilter.zoomBlur()
            blur.inputImage = zoomed.clampedToExtent()
            blur.center = CGPoint(x: bounds.midX, y: bounds.midY)
            blur.amount = Float(push / 2)
            zoomed = blur.outputImage ?? zoomed
        }
        return zoomed.cropped(to: bounds)
    }

    private func view(at time: Double) -> (scale: Double, focus: CGPoint) {
        let state = plan.state(at: time)
        return (1 + ((state.scale ?? style.zoom) - 1) * state.amount, state.focus)
    }

    /// A yellow ring that widens and fades where the click was.
    private func ring(for click: ClickTrack.Click, at time: Double, over image: CIImage) -> CIImage {
        let age = (time - click.time) / Self.ringLasts
        guard age >= 0, age < 1 else { return image }
        let widest = max(source.width, source.height) * 0.025, radius = widest * (0.4 + 0.6 * ZoomPlan.smooth(age))
        let center = CGPoint(x: click.x * source.width, y: click.y * source.height)
        func disc(_ radius: CGFloat, alpha: CGFloat) -> CIImage {
            let gradient = CIFilter.radialGradient()
            gradient.center = center
            gradient.radius0 = Float(max(radius - 1, 0))
            gradient.radius1 = Float(radius)
            gradient.color0 = CIColor(red: 1, green: 0.8, blue: 0, alpha: alpha)
            gradient.color1 = CIColor(red: 1, green: 0.8, blue: 0, alpha: 0)
            let box = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            return (gradient.outputImage ?? CIImage.empty()).cropped(to: box)
        }
        let ring = CIFilter.sourceOutCompositing()
        ring.inputImage = disc(radius, alpha: 1 - age)
        ring.backgroundImage = disc(radius * 0.8, alpha: 1)
        return (ring.outputImage ?? CIImage.empty()).composited(over: image).cropped(to: image.extent)
    }
}
