import SwiftUI

/// What the popover of one zoomed part holds.
struct ZoomPartView: View {
    @ObservedObject var model: VideoStyleModel
    let id: Int
    let remove: () -> Void

    private var part: ZoomPart? { model.zooms.first { $0.id == id } }

    var body: some View {
        if let part {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Slider(value: Binding(get: { part.scale ?? model.style.zoom }, set: { scale in model.changeZoom(id) { $0.scale = scale } }), in: VideoStyle.zooms) {
                        Text(String(localized: .videoZoom))
                    }
                    Text(verbatim: (part.scale ?? model.style.zoom).formatted(.number.precision(.fractionLength(1))) + "×")
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                }
                if model.knowsPointer {
                    Picker(String(localized: .zoomOn), selection: Binding(get: { part.spot != nil }, set: { fixed in
                        model.changeZoom(id) { $0.spot = fixed ? model.focus(of: part) : nil }
                    })) {
                        Text(String(localized: .zoomPointer)).tag(false)
                        Text(String(localized: .zoomSpot)).tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                if let spot = part.spot {
                    ZoomSpotPicker(picture: model.zoomPicture, aspect: model.source.width / max(model.source.height, 1), scale: part.scale ?? model.style.zoom, spot: spot) { spot in
                        model.changeZoom(id) { $0.spot = spot }
                    }
                    Text(String(localized: .zoomSpotHint)).font(.footnote).foregroundStyle(.secondary)
                }
                Button(String(localized: .zoomRemove), role: .destructive, action: remove)
            }
            .padding(16)
            .frame(width: 280)
        }
    }
}

/// The picture with a frame on what fills the screen; it is dragged, or goes
/// where the picture is clicked.
struct ZoomSpotPicker: View {
    let picture: CGImage?
    let aspect: CGFloat
    let scale: Double
    let spot: CGPoint
    let onChange: (CGPoint) -> Void

    /// As wide as the popover, less for a tall recording.
    private var height: CGFloat { min(248 / max(aspect, 0.1), 200) }

    var body: some View {
        GeometryReader { place in
            let size = place.size, crop = ZoomPlan.crop(scale: scale, focus: spot)
            let frame = CGRect(x: crop.minX * size.width, y: (1 - crop.maxY) * size.height, width: crop.width * size.width, height: crop.height * size.height)
            ZStack(alignment: .topLeading) {
                Color.black
                if let picture { Image(decorative: picture, scale: 1).resizable() }
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: size))
                    path.addRect(frame)
                }
                .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                Rectangle().strokeBorder(Color.accentColor, lineWidth: 2).frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { onChange(Self.spot(at: $0.location, in: size, scale: scale)) })
        }
        .frame(width: height * aspect, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityLabel(String(localized: .zoomSpot))
    }

    /// The middle of what is shown when the picture is pressed at `point`.
    static func spot(at point: CGPoint, in size: CGSize, scale: Double) -> CGPoint {
        guard size.width > 0, size.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let crop = ZoomPlan.crop(scale: scale, focus: CGPoint(x: point.x / size.width, y: 1 - point.y / size.height))
        return CGPoint(x: crop.midX, y: crop.midY)
    }
}
