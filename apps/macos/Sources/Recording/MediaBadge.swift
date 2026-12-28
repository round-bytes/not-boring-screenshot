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

/// The mark on a recording's picture: a play symbol with the length, or
/// "GIF". Its colours are fixed, so it reads the same over any picture.
@MainActor
struct MediaBadge {
    let text: String
    private let symbol: NSImage?

    static let height: CGFloat = 20
    /// From the picture's edges: as far in as a card's corner buttons.
    static let inset = ThumbnailView.cornerInset
    private static let padding: CGFloat = 8, gap: CGFloat = 4

    /// nil for a screenshot.
    init?(media: MediaType, duration: TimeInterval?) {
        switch media {
        case .image: return nil
        case .gif:
            text = "GIF"
            symbol = nil
        case .video:
            // Rounded, and never no time at all.
            text = duration.map { RecordingTime.text(max($0.rounded(), 1)) } ?? ""
            symbol = Icon.image(.play, String(localized: .cardRecording), for: .chevron)
        }
    }

    private var label: NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: Typography.cardStatus, .foregroundColor: OverlayLayout.cardInk])
    }

    var size: CGSize {
        let parts = [symbol?.size.width ?? 0, text.isEmpty ? 0 : ceil(label.size().width)].filter { $0 > 0 }
        return CGSize(width: ceil(parts.reduce(0, +) + CGFloat(max(parts.count - 1, 0)) * Self.gap + 2 * Self.padding), height: Self.height)
    }

    /// Draws the badge with its lower left corner at `origin` (y up).
    func draw(at origin: CGPoint) {
        let frame = CGRect(origin: origin, size: size)
        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: frame, xRadius: Self.height / 2, yRadius: Self.height / 2).fill()
        var x = frame.minX + Self.padding
        if let symbol {
            ChromeDrawing.draw(symbol, in: CGRect(origin: CGPoint(x: x, y: frame.midY - symbol.size.height / 2), size: symbol.size), tint: OverlayLayout.cardInk)
            x += symbol.size.width + Self.gap
        }
        let line = label.size()
        label.draw(at: CGPoint(x: x, y: (frame.midY - line.height / 2).rounded()))
    }
}

/// The badge as a view that lets clicks through.
final class MediaBadgeView: NSView {
    let badge: MediaBadge

    init(_ badge: MediaBadge) {
        self.badge = badge
        super.init(frame: CGRect(origin: .zero, size: badge.size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { badge.draw(at: .zero) }
}
