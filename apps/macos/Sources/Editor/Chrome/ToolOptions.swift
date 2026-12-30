import Foundation

/// One option pill in the editor's top bar.
enum ToolOption: Equatable {
    case color, strokeWidth, fontSize, textStyle, arrowStyle, counterStyle,
         redactionStyle, redactionStrength, spotlightForm, spotlightStrength, lock
}

/// Which options a tool shows, in the bar's order.
enum ToolOptions {
    /// `tool` is the one whose options apply (`Editor.optionsTool()`): the
    /// tool in use, or that of the drawing it works on. `redaction` is the
    /// style the Redaction options show (Black Out has no strength).
    static func options(for tool: Tool?, redaction: RedactionStyle) -> [ToolOption] {
        switch tool {
        case nil, .select, .crop: return []
        case .rectangle, .ellipse, .line: return [.color, .strokeWidth]
        // The lock: draw over what is there, or pick it up.
        case .pencil, .highlighter: return [.color, .strokeWidth, .lock]
        case .filledRectangle: return [.color]
        case .arrow: return [.color, .strokeWidth, .arrowStyle]
        case .text: return [.color, .fontSize, .textStyle]
        case .counter: return [.color, .strokeWidth, .counterStyle]
        case .redaction: return redaction == .blackOut ? [.redactionStyle] : [.redactionStyle, .redactionStrength]
        case .spotlight: return [.spotlightForm, .spotlightStrength]
        }
    }
}

/// The buttons left of the tool strip. Crop is a mode; the others open
/// panels.
enum EditorPanel: CaseIterable {
    case crop, addScreenshot, background
}

/// A change made with one of the option pills.
enum StyleChange: Equatable {
    case color(FfiColor), strokeWidth(Float), fontSize(Float), textStyle(TextStyle), arrowStyle(ArrowStyle),
         counterStyle(CounterStyle), nextNumber(UInt32), redactionStyle(RedactionStyle), redactionStrength(Float),
         spotlightForm(SpotlightForm), spotlightStrength(Float), drawsOver(Bool)
}

/// Everything the top bar shows.
struct EditorChromeState: Equatable {
    var tool: Tool
    var style: FfiStyle
    var options: [ToolOption]
    var redaction: RedactionStyle
    var spotlightForm: SpotlightForm
    var spotlightStrength: Float
    /// The number the next counter gets.
    var nextNumber: UInt32 = 1
    /// The pencil and highlighter draw over what is there: the lock is closed.
    var drawsOver = true
    var litPanels: Set<EditorPanel>
    var availablePanels: Set<EditorPanel>
    var colorNames: Bool
    /// False while the image is being written or text is typed: Save As
    /// and Done wait.
    var canFinish = true
    /// Crop mode's controls, in place of the tools; nil outside crop mode.
    var crop: CropChromeState?
}

/// What the crop bars show.
struct CropChromeState: Equatable {
    var aspect: CropAspect
    /// The fields hold a custom ratio's two terms rather than pixels.
    var isCustom: Bool
    /// The width and height fields: the frame's size in pixels, or the
    /// custom ratio's terms.
    var width: UInt32
    var height: UInt32
    var snapping: Bool
    /// The capture is cropped, extended, turned, flipped or scaled:
    /// "Revert to Original" can undo that.
    var canRevert: Bool
    /// What fills the canvas past the capture.
    var fill = FfiColor(r: 0, g: 0, b: 0, a: 255)
    /// The exported image's size in pixels, which the Image size pill reads.
    var finalWidth: UInt32 = 0
    var finalHeight: UInt32 = 0
    /// The exported image's size relative to the frame, 0.05...1.
    var outputScale: Float = 1
}

/// A choice from the crop aspect popup.
enum CropAspectChoice: Equatable {
    case freeform, original, ratio(UInt32, UInt32), custom
}

/// One of the crop size fields.
enum CropField: Equatable {
    case width, height
}

/// What the crop controls in both bars ask for.
@MainActor
protocol CropControlsDelegate: AnyObject {
    func cropChoseAspect(_ choice: CropAspectChoice)
    /// A whole number above zero typed into a field.
    func cropTyped(_ value: UInt32, in field: CropField)
    func cropSwap()
    func cropCancel()
    func cropApply()
    func cropSetSnapping(_ on: Bool)
    func cropRevert()
    /// Return in a field: the value is in; the keyboard can go back.
    func cropFieldsDone()
    /// A colour for the canvas past the capture.
    func cropSetFill(_ color: FfiColor)
    /// A quarter turn anticlockwise.
    func cropRotate()
    /// Left to right; top to bottom with Option held.
    func cropFlip(vertical: Bool)
    /// One of the Image size presets (1, 0.75, 0.5, 0.25).
    func cropSetImageScale(_ scale: Float)
    /// "Custom…" in the Image size menu: the sheet asks for a size.
    func cropCustomImageSize()
}
