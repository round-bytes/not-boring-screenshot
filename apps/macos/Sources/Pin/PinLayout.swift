import CoreGraphics

/// Where a pin's hover controls sit, in the pin's own coordinates (origin at
/// the bottom left). A control that does not fit is left out: first the size
/// readout, then the drag handle; a pin too small for two buttons has only
/// the one that closes it, nearer its corner. The right-click menu and the keys
/// work at any size.
struct PinLayout: Equatable {
    var close: CGRect?
    var size: CGRect?
    var lock: CGRect?
    var drag: CGRect?

    /// The round buttons are as large as a quick-access card's corner buttons.
    static let buttonDiameter = ThumbnailView.cornerButtonSize
    static let inset: CGFloat = 10
    static let gap: CGFloat = 8
    static let readoutSize = CGSize(width: 49, height: 18)
    static let dragSize = CGSize(width: 52, height: buttonDiameter)
    static let dragCornerRadius: CGFloat = 6
    /// From the handle's sides to the middle of its lines.
    static let dragGripInset: CGFloat = 9.5
    /// From the corner to the lone button of a small pin.
    static let smallInset: CGFloat = 5

    /// The smallest pin that shows the two buttons.
    static let minimumForButtons = CGSize(width: inset * 2 + buttonDiameter * 2 + gap, height: inset * 2 + buttonDiameter)
    /// The smallest pin that shows one.
    static let minimumForClose = CGSize(width: smallInset * 2 + buttonDiameter, height: smallInset * 2 + buttonDiameter)
    /// The narrowest pin that also shows the size readout between them.
    static let minimumWidthForReadout = inset * 2 + buttonDiameter * 2 + gap * 2 + readoutSize.width
    /// The shortest pin that also shows the drag handle under them.
    static let minimumHeightForDrag = inset * 2 + buttonDiameter + gap + dragSize.height

    static let none = PinLayout()

    static func controls(in size: CGSize) -> PinLayout {
        let d = buttonDiameter
        guard size.width >= minimumForButtons.width, size.height >= minimumForButtons.height else {
            guard size.width >= minimumForClose.width, size.height >= minimumForClose.height else { return .none }
            return PinLayout(close: CGRect(x: smallInset, y: size.height - smallInset - d, width: d, height: d))
        }
        let top = size.height - inset - d
        var layout = PinLayout()
        layout.close = CGRect(x: inset, y: top, width: d, height: d)
        layout.lock = CGRect(x: size.width - inset - d, y: top, width: d, height: d)
        if size.width >= minimumWidthForReadout {
            layout.size = CGRect(x: ((size.width - readoutSize.width) / 2).rounded(),
                                 y: top + (d - readoutSize.height) / 2,
                                 width: readoutSize.width, height: readoutSize.height)
        }
        if size.height >= minimumHeightForDrag {
            layout.drag = CGRect(x: ((size.width - dragSize.width) / 2).rounded(), y: inset,
                                 width: dragSize.width, height: dragSize.height)
        }
        return layout
    }
}
