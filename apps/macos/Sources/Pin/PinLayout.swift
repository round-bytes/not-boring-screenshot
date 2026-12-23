import CoreGraphics

/// Where a pin's hover controls sit, in the pin's own coordinates (origin at
/// the bottom left). A control that does not fit is left out: first the size
/// readout, then the drag handle, and on a pin too small for two buttons,
/// everything. The right-click menu and the keys work at any size.
struct PinLayout: Equatable {
    var close: CGRect?
    var size: CGRect?
    var lock: CGRect?
    var drag: CGRect?

    /// The round buttons match a quick-access card's corner buttons.
    static let buttonDiameter = ThumbnailView.cornerButtonSize
    static let inset = ThumbnailView.cornerInset
    static let gap: CGFloat = 8
    static let readoutSize = CGSize(width: 52, height: 22)
    static let dragSize = CGSize(width: 56, height: buttonDiameter)

    /// The smallest pin that shows the two buttons.
    static let minimumForButtons = CGSize(width: inset * 2 + buttonDiameter * 2 + gap, height: inset * 2 + buttonDiameter)
    /// The narrowest pin that also shows the size readout between them.
    static let minimumWidthForReadout = inset * 2 + buttonDiameter * 2 + gap * 2 + readoutSize.width
    /// The shortest pin that also shows the drag handle under them.
    static let minimumHeightForDrag = inset * 2 + buttonDiameter + gap + dragSize.height

    static let none = PinLayout()

    static func controls(in size: CGSize) -> PinLayout {
        guard size.width >= minimumForButtons.width, size.height >= minimumForButtons.height else { return .none }
        let d = buttonDiameter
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
