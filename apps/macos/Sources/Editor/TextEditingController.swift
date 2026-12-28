import AppKit

/// In-place text editing: a native text view over the canvas, in the bundled
/// font at the size and colour the core will render, committed back to the
/// core as one change.
@MainActor
final class TextEditingController: NSObject, NSTextViewDelegate {
    private weak var canvas: CanvasView?
    private let request: TextEditRequest
    private let textView: InPlaceTextView
    private let onFinish: (EditorEvent) -> Void
    private var finished = false

    /// Line height the core uses, as a multiple of the font size.
    private static let lineHeight: CGFloat = 1.25

    init(canvas: CanvasView, request: TextEditRequest, onFinish: @escaping (EditorEvent) -> Void) {
        self.canvas = canvas
        self.request = request
        self.onFinish = onFinish
        textView = InPlaceTextView(frame: .zero)
        super.init()
        textView.delegate = self
        textView.string = request.text
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = false
        textView.isHorizontallyResizable = true
        textView.isVerticallyResizable = true
        textView.focusRingType = .none
        textView.onCommit = { [weak self] in self?.commit() }
        applyStyle()
        canvas.addSubview(textView)
        reposition()
        canvas.window?.makeFirstResponder(textView)
        textView.selectAll(nil)
    }

    var isActive: Bool { !finished }
    var id: UInt64? { request.id }

    /// Font size in view points for the current zoom.
    private var fontPoints: CGFloat {
        guard let canvas, let vm = canvas.viewport else { return CGFloat(request.style.fontSize) }
        return CGFloat(request.style.fontSize) * canvas.decoded.scale * vm.zoom
    }

    private func applyStyle() {
        let size = max(fontPoints, 1)
        let font = Self.font(for: request.style.textStyle, size: size)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = size * Self.lineHeight
        paragraph.maximumLineHeight = size * Self.lineHeight
        let style = request.style
        let colour = EditorPalette.color(style.color)
        let textColour: NSColor
        let boxed = [.boxed, .roundedBoxed, .monospacedBoxed].contains(style.textStyle)
        textView.wantsLayer = style.textStyle == .roundedBoxed
        textView.layer?.cornerRadius = style.textStyle == .roundedBoxed ? size * Self.lineHeight / 2 : 0
        if boxed {
            textView.drawsBackground = true
            textView.backgroundColor = colour
            textColour = Self.contrasting(style.color)
        } else {
            textView.drawsBackground = false
            textColour = colour
        }
        textView.font = font
        textView.textColor = textColour
        textView.insertionPointColor = textColour
        textView.defaultParagraphStyle = paragraph
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColour, .paragraphStyle: paragraph]
        if style.textStyle == .outlined {
            // Close to the rendered outline while typing: AppKit strokes over
            // the fill (a negative width keeps the fill), so a thinner stroke
            // than the core's 12% stands in for it.
            attributes[.strokeColor] = Self.contrasting(style.color)
            attributes[.strokeWidth] = -6
        }
        textView.typingAttributes = attributes
        if let storage = textView.textStorage, storage.length > 0 {
            storage.setAttributes(textView.typingAttributes, range: NSRange(location: 0, length: storage.length))
        }
    }

    /// The font the core draws `style` in.
    static func font(for style: TextStyle, size: CGFloat) -> NSFont {
        switch style {
        case .rounded, .roundedBoxed: Typography.rounded(size: size, weight: .semibold)
        case .monospaced, .monospacedBoxed: .monospacedSystemFont(ofSize: size, weight: .semibold)
        case .plain, .outlined, .boxed: CoreBridge.defaultFont(size: size)
        }
    }

    /// The core's rule: white text on dark colours, black on light ones.
    nonisolated static func contrasting(_ c: FfiColor) -> NSColor {
        func linear(_ v: UInt8) -> Double {
            let s = Double(v) / 255
            return s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
        return luminance > 0.6 ? .black : .white
    }

    /// Follows zoom and pan.
    func reposition() {
        guard let canvas, let vm = canvas.viewport else { return }
        applyStyle()
        let origin = vm.viewRect(fromImage: CGRect(x: CGFloat(request.origin.x), y: CGFloat(request.origin.y), width: 0, height: 0)).origin
        textView.setFrameOrigin(origin)
        // Lines break where the core will break them.
        let column = vm.viewRect(fromImage: CGRect(x: 0, y: 0, width: CGFloat(request.wrapWidth), height: 0)).width
        textView.textContainer?.containerSize = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
        grow()
    }

    private func grow() {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let line = max(fontPoints, 1) * Self.lineHeight
        textView.setFrameSize(NSSize(width: max(ceil(used.width) + 2, 2), height: max(ceil(used.height), line)))
    }

    func textDidChange(_ notification: Notification) {
        grow()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            commit()
            return true
        }
        return false
    }

    func textDidEndEditing(_ notification: Notification) {
        commit()
    }

    /// Sends the text to the core and removes the text view. Never while an
    /// input method is composing.
    func commit() {
        guard !finished, !textView.hasMarkedText() else { return }
        finished = true
        let text = textView.string
        textView.delegate = nil
        textView.removeFromSuperview()
        guard let canvas else { return }
        let event = canvas.editor.commitText(id: request.id, origin: request.origin, text: text)
        canvas.window?.makeFirstResponder(canvas)
        onFinish(event)
    }
}

/// The text view: ⌘Return commits; input-method composition is left alone.
final class InPlaceTextView: NSTextView {
    var onCommit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            onCommit?()
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⌘Return belongs to the text while it is being edited, not to Done.
        if window?.firstResponder === self, event.keyCode == 36 || event.keyCode == 76,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            if !hasMarkedText() { onCommit?() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
