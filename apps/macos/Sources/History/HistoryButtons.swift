import AppKit
import SwiftUI

/// A button of the strip, drawn plain: a filter chip, which is filled with the
/// accent colour while it is the chosen one, or Restore, which always is.
@MainActor
final class HistoryButton: NSButton {
    private let least: CGSize
    private let symbol: NSImage?
    private let isAlwaysFilled: Bool
    private static let symbolGap: CGFloat = 5

    static func chip(_ title: String) -> HistoryButton {
        let chip = HistoryButton(title, symbol: nil, least: ChromeDrawing.historyChipSize, isAlwaysFilled: false)
        chip.setButtonType(.pushOnPushOff)
        return chip
    }

    static func restore() -> HistoryButton {
        HistoryButton(String(localized: .historyRestore), symbol: Icon.image("return", "", for: .menu),
                      least: ChromeDrawing.historyRestoreSize, isAlwaysFilled: true)
    }

    private init(_ title: String, symbol: NSImage?, least: CGSize, isAlwaysFilled: Bool) {
        self.symbol = symbol
        self.least = least
        self.isAlwaysFilled = isAlwaysFilled
        super.init(frame: .zero)
        self.title = title
        isBordered = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var isFilled: Bool { isAlwaysFilled || state == .on }

    private var words: NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: Typography.history, .foregroundColor: isFilled ? NSColor.white : ChromeDrawing.dimInk,
        ])
    }

    private var contentWidth: CGFloat { words.size().width + (symbol.map { $0.size.width + Self.symbolGap } ?? 0) }

    override var intrinsicContentSize: NSSize {
        NSSize(width: max(least.width, (contentWidth + 2 * ChromeDrawing.historyChipPadding).rounded()), height: least.height)
    }

    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { shape.fill() }

    private var shape: NSBezierPath { .continuous(bounds, radius: ChromeDrawing.historyButtonRadius) }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isFilled ? NSColor.controlAccentColor : ChromeDrawing.barFieldWell
        (isHighlighted ? fill.withSystemEffect(.pressed) : fill).setFill()
        shape.fill()
        var x = bounds.midX - contentWidth / 2
        if let symbol {
            ChromeDrawing.draw(symbol, in: CGRect(origin: CGPoint(x: x, y: bounds.midY - symbol.size.height / 2), size: symbol.size), tint: .white)
            x += symbol.size.width + Self.symbolGap
        }
        let size = words.size()
        words.draw(at: CGPoint(x: x, y: bounds.midY - size.height / 2))
    }
}

/// The strip's "…": three dots, on a plate while it is pressed.
@MainActor
final class HistoryMoreButton: NSButton {
    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        toolTip = String(localized: .historyMore)
        setAccessibilityLabel(String(localized: .historyMore))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize { ChromeDrawing.historyMoreSize }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted {
            ChromeDrawing.barFieldWell.setFill()
            NSBezierPath.continuous(bounds, radius: ChromeDrawing.historyButtonRadius).fill()
        }
        ChromeDrawing.dimInk.setFill()
        let side = ChromeDrawing.historyDotSide
        for step in [-1, 0, 1] as [CGFloat] {
            NSBezierPath(ovalIn: CGRect(x: bounds.midX + step * ChromeDrawing.historyDotStep - side / 2, y: bounds.midY - side / 2,
                                        width: side, height: side)).fill()
        }
    }
}

extension NSBezierPath {
    /// A rectangle with the system's smooth corners.
    static func continuous(_ rect: CGRect, radius: CGFloat) -> NSBezierPath {
        NSBezierPath(cgPath: Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath)
    }
}
