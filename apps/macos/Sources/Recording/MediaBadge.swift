import AppKit

/// How the length of a recording is written: "1:05", "1:02:05".
enum RecordingTime {
    static func text(_ seconds: TimeInterval) -> String {
        let whole = Int(max(seconds, 0)), minutes = whole / 60 % 60
        let end = String(format: "%02d", whole % 60)
        return whole < 3600 ? "\(minutes):\(end)" : "\(whole / 3600):\(String(format: "%02d", minutes)):\(end)"
    }

    /// To the tenth of a second: "1:05.4".
    static func exact(_ seconds: TimeInterval) -> String {
        let tenths = Int((max(seconds, 0) * 10).rounded())
        return "\(text(TimeInterval(tenths / 10))).\(tenths % 10)"
    }
}

/// The band along the foot of a recording's card, and of its picture in the
/// history: a camera and the length, or "GIF", and how large the file is.
final class MediaFooter: NSView {
    static let height: CGFloat = 25
    private static let leadingInset: CGFloat = 9, trailingInset: CGFloat = 8, gap: CGFloat = 7

    /// "39s", "1:05" or "GIF".
    let text: String
    /// "55 MB"; nil when it is not known.
    let sizeText: String?
    private let symbol: NSImage?

    /// nil for a screenshot.
    init?(media: MediaType, duration: TimeInterval?, fileSize: Int64?) {
        switch media {
        case .image: return nil
        case .gif:
            text = "GIF"
            symbol = nil
        case .video:
            text = duration.map(Self.length) ?? ""
            symbol = Icon.image(.recordVideo, String(localized: .cardRecording), for: .card)
        }
        sizeText = fileSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Under a minute in seconds alone; never no time at all.
    private static func length(_ seconds: TimeInterval) -> String {
        let whole = max(seconds.rounded(), 1)
        guard whole < 60 else { return RecordingTime.text(whole) }
        return Duration.seconds(whole).formatted(.units(allowed: [.seconds], width: .narrow))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        OverlayLayout.footerFill.setFill()
        bounds.fill()
        var x = bounds.minX + Self.leadingInset
        if let symbol {
            ChromeDrawing.draw(symbol, in: CGRect(origin: CGPoint(x: x, y: bounds.midY - symbol.size.height / 2), size: symbol.size),
                               tint: OverlayLayout.cardInk)
            x += symbol.size.width + Self.gap
        }
        write(text, Typography.card, OverlayLayout.cardInk) { _ in x }
        if let sizeText {
            write(sizeText, Typography.cardDetail, OverlayLayout.cardSecondaryInk) { bounds.maxX - Self.trailingInset - $0 }
        }
    }

    /// Writes `text` centred on the band's height, from where `x` puts a line
    /// of its width.
    private func write(_ text: String, _ font: NSFont, _ ink: NSColor, x: (CGFloat) -> CGFloat) {
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: ink]), size = line.size()
        line.draw(at: CGPoint(x: x(size.width), y: (bounds.midY - size.height / 2).rounded()))
    }
}
