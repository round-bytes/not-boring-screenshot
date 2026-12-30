import AppKit

/// The pictures in the option pills' menus: what a choice looks like,
/// beside its name.
@MainActor
enum MenuSample {
    /// `image` as the choices not in use show it.
    static func dimmed(_ image: NSImage) -> NSImage {
        let faint = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.45)
            return true
        }
        faint.isTemplate = image.isTemplate
        faint.accessibilityDescription = image.accessibilityDescription
        return faint
    }

    private static func picture(_ size: NSSize, _ label: String, _ draw: @escaping (CGContext) -> Void) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(context)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }

    // MARK: Text

    /// "Aa", larger with each step of the size table, centred in one column.
    static func fontSize(step: Int, of count: Int, _ label: String) -> NSImage {
        let points = 7 + 13 * CGFloat(step) / CGFloat(max(1, count - 1))
        let letters = NSAttributedString(string: "Aa", attributes: [.font: NSFont.systemFont(ofSize: points), .foregroundColor: NSColor.black])
        let size = letters.size()
        return picture(NSSize(width: 26, height: size.height.rounded(.up)), label) { _ in
            letters.draw(at: NSPoint(x: 13 - size.width / 2, y: 0))
        }
    }

    /// The word "Text" in `style`.
    static func text(_ style: TextStyle, _ label: String) -> NSImage {
        let size = NSSize(width: 44, height: 20)
        let font = TextEditingController.font(for: style, size: 13)
        func word(_ extra: [NSAttributedString.Key: Any] = [:]) -> NSAttributedString {
            NSAttributedString(string: String(localized: .toolText),
                               attributes: [.font: font, .foregroundColor: NSColor.black].merging(extra) { $1 })
        }
        let extent = word().size()
        let origin = NSPoint(x: (size.width - extent.width) / 2, y: (size.height - extent.height) / 2)
        return picture(size, label) { context in
            switch style {
            case .plain, .rounded, .monospaced:
                word().draw(at: origin)
            case .outlined:
                word([.strokeWidth: 6, .strokeColor: NSColor.black]).draw(at: origin)
            case .boxed, .monospacedBoxed, .roundedBoxed:
                let box = CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2)
                let radius: CGFloat = style == .roundedBoxed ? 7 : style == .boxed ? 3 : 0
                context.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil))
                context.setFillColor(NSColor.black.cgColor)
                context.fillPath()
                context.setBlendMode(.destinationOut)
                word().draw(at: origin)
            }
        }
    }

    // MARK: Arrows

    /// An arrow in `style`, pointing left.
    static func arrow(_ style: ArrowStyle, _ label: String) -> NSImage {
        picture(NSSize(width: 30, height: 16), label) { context in
            context.setFillColor(NSColor.black.cgColor)
            context.setStrokeColor(NSColor.black.cgColor)
            switch style {
            case .tapered, .fancy, .straight:
                let sweep: CGFloat = style == .fancy ? 3 : 0
                let tail: CGFloat = style == .straight ? 1.2 : 0.4
                context.addLines(between: [CGPoint(x: 28, y: 8 + tail), CGPoint(x: 11, y: 9.2), CGPoint(x: 11 + sweep, y: 13), CGPoint(x: 2, y: 8),
                                           CGPoint(x: 11 + sweep, y: 3), CGPoint(x: 11, y: 6.8), CGPoint(x: 28, y: 8 - tail)])
                context.closePath()
                context.fillPath()
            case .curved, .double:
                // An arc with open heads.
                let left = CGPoint(x: 3, y: 4), right = CGPoint(x: 27, y: 4)
                context.setLineWidth(1.6)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.move(to: left)
                context.addQuadCurve(to: right, control: CGPoint(x: 15, y: 20))
                context.addLines(between: [CGPoint(x: 3, y: 9.5), left, CGPoint(x: 8.5, y: 4)])
                if style == .double {
                    context.addLines(between: [CGPoint(x: 27, y: 9.5), right, CGPoint(x: 21.5, y: 4)])
                }
                context.strokePath()
            }
        }
    }
}
