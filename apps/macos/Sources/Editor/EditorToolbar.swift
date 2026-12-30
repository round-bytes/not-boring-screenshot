import AppKit

/// Names, glyphs and commands of the editor's tools.
enum EditorTools {
    struct Info {
        let tool: Tool
        let name: String
        /// The command whose shortcut picks the tool (Settings → Shortcuts).
        let command: EditorCommand
        let role: Icon.Role
    }

    /// The tool strip, in the order shown. Keys come from the
    /// shortcut store.
    static let strip: [Info] = [
        Info(tool: .select, name: String(localized: .toolMove), command: .toolMove, role: .move),
        Info(tool: .rectangle, name: String(localized: .toolRectangle), command: .toolRectangle, role: .rectangle),
        Info(tool: .filledRectangle, name: String(localized: .toolFilledRectangle), command: .toolFilledRectangle, role: .filledRectangle),
        Info(tool: .ellipse, name: String(localized: .toolEllipse), command: .toolEllipse, role: .ellipse),
        Info(tool: .line, name: String(localized: .toolLine), command: .toolLine, role: .line),
        Info(tool: .arrow, name: String(localized: .toolArrow), command: .toolArrow, role: .arrow),
        Info(tool: .text, name: String(localized: .toolText), command: .toolText, role: .text),
        Info(tool: .redaction, name: String(localized: .toolRedaction), command: .toolRedaction, role: .redaction),
        Info(tool: .spotlight, name: String(localized: .toolSpotlight), command: .toolSpotlight, role: .spotlight),
        Info(tool: .counter, name: String(localized: .toolCounter), command: .toolCounter, role: .counter),
        Info(tool: .pencil, name: String(localized: .toolDraw), command: .toolDraw, role: .draw),
        Info(tool: .highlighter, name: String(localized: .toolHighlighter), command: .toolHighlighter, role: .highlighter),
    ]

    /// Crop: a panel button beside the strip, not one of its tools.
    static let crop = Info(tool: .crop, name: String(localized: .editorCrop), command: .toolCrop, role: .crop)

    /// Every tool a key can pick: the strip, then Crop.
    static let all: [Info] = strip + [crop]

    /// What the Redaction tool draws, in the style control's order.
    struct RedactionStyleInfo {
        let style: RedactionStyle
        let name: String
        let role: Icon.Role
        /// The kind of annotation the style draws.
        let kind: ShapeKind
    }

    static let redactionStyles: [RedactionStyleInfo] = [
        RedactionStyleInfo(style: .pixelate, name: String(localized: .toolPixelate), role: .redaction, kind: .pixelate),
        RedactionStyleInfo(style: .secureBlur, name: String(localized: .toolSecureBlur), role: .secureBlur, kind: .secureBlur),
        RedactionStyleInfo(style: .blur, name: String(localized: .toolBlur), role: .smoothBlur, kind: .blur),
        RedactionStyleInfo(style: .blackOut, name: String(localized: .toolBlackOut), role: .blackOut, kind: .blackOut),
    ]

    static let otherSymbols = [
        "square", "square.fill", "textformat", "character.textbox", "arrow.uturn.backward", "arrow.uturn.forward",
        "doc.on.doc", "square.and.arrow.down", "square.and.arrow.down.on.square", "pin",
        "hand.draw", "line.diagonal",
    ]

    static func image(_ symbol: String, _ label: String, weight: NSFont.Weight? = nil) -> NSImage? {
        Icon.image(symbol, label, for: .toolbar, weight: weight)
    }
}

/// The face of the Drag Me pill: grip, "Drag Me", grip. Dragging it starts
/// a file drag of the flattened result.
@MainActor
final class DragHandleView: NSView, NSDraggingSource {
    /// Flattens and returns a readably named copy to drag, or nil.
    var fileForDrag: (() -> URL?)?
    var dragEnded: ((NSDragOperation) -> Void)?
    private var downEvent: NSEvent?
    private let parts: [PillPart]

    override init(frame: NSRect) {
        let grip = Icon.image(.dragGrip, "")
        parts = [grip.map { PillPart.image($0) }, .text(String(localized: .editorDragMe)), grip.map { PillPart.image($0) }].compactMap { $0 }
        super.init(frame: frame)
        toolTip = String(localized: .editorDragMeHint)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(String(localized: .editorDragMeLabel))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var naturalWidth: CGFloat { 10.5 * 2 + ChromeDrawing.width(of: parts, font: Typography.dragMe) }

    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    override func draw(_ dirtyRect: NSRect) {
        ChromeDrawing.draw(parts, in: bounds, ink: .labelColor.withAlphaComponent(0.7), scale: scale, font: Typography.dragMe)
    }

    /// Where each part (grip, text, grip) is drawn.
    func frames() -> [NSRect] { ChromeDrawing.frames(of: parts, in: bounds, scale: scale, font: Typography.dragMe) }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        downEvent = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down = downEvent else { return }
        downEvent = nil
        guard let url = fileForDrag?() else { return }
        beginDraggingSession(with: [Self.draggingItem(for: url)], event: down, source: self)
    }

    /// What a drag carries: the file, shown as its icon.
    static func draggingItem(for url: URL) -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let image = NSWorkspace.shared.icon(forFile: url.path)
        item.setDraggingFrame(NSRect(x: 0, y: 0, width: 32, height: 32), contents: image)
        return item
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated { dragEnded?(operation) }
    }
}
