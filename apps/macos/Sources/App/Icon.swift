import AppKit
import SwiftUI

/// How every glyph in the app is drawn: minimal outline shapes at a heavy,
/// even weight. Views ask here for an image and never set a symbol's
/// weight or size themselves, so the whole app changes in one place.
enum Icon {
    /// Where a glyph is shown; decides its size and weight.
    enum Place {
        /// Editor toolbar and bottom bar.
        case toolbar
        /// Small round buttons on a quick-access card or a pinned image.
        case card
        /// Beside a menu item's title.
        case menu
        /// The app's item in the menu bar.
        case menuBar
        /// The tabs of the settings window.
        case tab
        /// Above a mode's name in the capture panels.
        case mode
        /// The small chevron after a pill's content in the editor's bars.
        case chevron
        /// A cell of the record bar's grid: lighter and smaller than a mode's
        /// glyph, so a cell is not filled by it.
        case gridCell
        /// The start of a row of the record bar's list: a filled glyph, a
        /// little wider than a cell's glyph is tall.
        case listRow
        /// Over a card's status words ("Link copied"): larger than the card's
        /// buttons' glyphs, at the words' weight.
        case cardStatus
        /// In the small cancel at the end of an upload's bar.
        case uploadCancel
        /// Above the centred sentence of a settings pane, as for the Cloud
        /// tab's account: large enough to lead the pane, at the tab's weight.
        case paneHero
        /// Before a line of a settings pane's small text: as tall as it.
        case paneNote

        /// Zero leaves the size to the system, which is what a menu and the
        /// settings toolbar expect of a symbol.
        var pointSize: CGFloat {
            switch self {
            // One point under the bars' text, so a glyph does not outweigh the label beside it.
            case .toolbar: Typography.toolbarSize - 1
            case .card: 11
            case .mode: 18
            // As tall as the app's own glyph there.
            case .menuBar: 15
            case .menu, .tab: 0
            case .chevron: 9
            case .gridCell: 15
            case .listRow: 17
            case .cardStatus: 14
            case .uploadCancel: 8
            case .paneHero: 32
            case .paneNote: 11
            }
        }

        var weight: NSFont.Weight {
            switch self {
            case .toolbar, .card, .chevron, .mode: .bold
            // Beside regular-weight text a bold glyph shouts; one step lighter.
            case .menu, .menuBar, .tab: .semibold
            // Thin strokes, as in the record bar's cells; the list's glyphs are filled.
            case .gridCell, .listRow: .medium
            case .paneHero, .paneNote: .semibold
            // As `Typography.uploadStatus`.
            case .cardStatus: .regular
            case .uploadCancel: .bold
            }
        }
    }

    /// How wide an SF Symbol's strokes are at `weight`, in a drawn glyph's
    /// 18-unit square: measured on the system's symbols at 14 points, where
    /// that square is 18 points. A drawing stroked so sits beside them.
    static func symbolStroke(_ weight: NSFont.Weight) -> CGFloat {
        switch weight {
        case .ultraLight: 0.33
        case .thin: 0.5
        case .light: 0.86
        case .medium: 1.35
        case .semibold: 1.5
        case .bold: 1.8
        case .heavy: 2.15
        case .black: 2.45
        default: 1.1
        }
    }

    /// The SF Symbol `symbol` drawn for `place`. `weight` overrides the
    /// place's own only where weight carries meaning (stroke width samples).
    static func image(_ symbol: String, _ label: String, for place: Place = .toolbar, weight: NSFont.Weight? = nil) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: place.pointSize, weight: weight ?? place.weight)
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }
}

/// A glyph in SwiftUI, at the app's weight.
struct IconImage: View {
    let symbol: String
    var weight: Font.Weight = .bold

    init(_ symbol: String, weight: Font.Weight = .bold) {
        self.symbol = symbol
        self.weight = weight
    }

    var body: some View {
        Image(systemName: symbol).fontWeight(weight)
    }
}

// MARK: Roles

extension Icon {
    /// Every glyph the editor shows, by what it stands for. Views ask for a
    /// role; only this table names a symbol or draws one.
    enum Role: String, CaseIterable {
        // panels
        case crop, addScreenshot, background
        // tools, in strip order
        case move, rectangle, filledRectangle, ellipse, line, arrow, text, redaction, spotlight, counter, draw, highlighter
        // options
        case chevronDown, strokeSample, arrowTapered, arrowStraight, arrowDouble, arrowCurved, textPlain, textRounded, textMonospaced,
             textOutlined, textBoxed, textRoundedBoxed, textMonospacedBoxed,
             formRoundedRect, formRect, formEllipse, filledEllipse, swap, rotate, flip
        // actions
        case share, pin, copy, upload, undo, redo, close, save, grip
        // an upload that went through: its link is copied
        case done
        // where uploads go (Settings › Cloud), and a failure there
        case googleDrive, notBoringCloud, failure
        // a pinned image's controls: the open padlock locks, the closed one unlocks
        case padlockOpen, padlockClosed, file
        // the Background panel: add, and the card's nine places in the frame
        case plus, alignTopLeft, alignTop, alignTopRight, alignLeft, alignCenter, alignRight, alignBottomLeft, alignBottom,
             alignBottomRight
        // capture modes and their panels
        case captureArea, captureFullscreen, captureWindow, captureScrolling, timer, recognizeText, expand,
             checked, unchecked
        // a recording, and what can be done with one in progress; the record bar's options
        case play, record, recordVideo, recordGIF, gifBadge, stop, pause, restart, discard, stopRecording, recordingOptions
        // where its sound comes from, on and off
        case microphone, microphoneOff, computerAudio, computerAudioOff
        // what is put into its picture, on and off
        case camera, cameraOff, clicks, keystrokes, keystrokesOff
        // the settings window's tabs
        case generalTab, wallpaperTab, shortcutsTab, quickAccessTab, recordingTab, screenshotsTab, annotateTab, cloudTab,
             advancedTab, aboutTab

        /// The SF Symbol for the role, where one fits; nil where the glyph
        /// is drawn here. Never one the system keeps for its own services
        /// (its `symbol_restrictions.strings`).
        var symbol: String? {
            switch self {
            case .crop: "crop"
            case .addScreenshot: "photo.badge.plus"
            case .move: "cursorarrow"
            case .rectangle: "square"
            case .filledRectangle: "square.fill"
            case .ellipse: "circle"
            case .filledEllipse: "circle.fill"
            case .line: "line.diagonal"
            case .arrow: "arrow.down.left"
            case .counter: "1.circle.fill"
            case .draw: "pencil"
            case .chevronDown: "chevron.down"
            case .swap: "arrow.left.and.right"
            case .rotate: "rotate.left"
            case .share: "square.and.arrow.up"
            case .pin: "pin"
            case .copy: "doc.on.doc"
            case .done: "checkmark"
            case .googleDrive, .cloudTab: "cloud"
            case .notBoringCloud: "server.rack"
            case .failure: "exclamationmark.triangle.fill"
            case .undo: "arrow.uturn.backward"
            case .redo: "arrow.uturn.forward"
            case .close: "xmark"
            case .save: "square.and.arrow.down"
            case .padlockOpen: "lock.open"
            case .padlockClosed: "lock"
            case .file: "doc.fill"
            case .plus: "plus"
            case .captureArea: "viewfinder"
            case .captureFullscreen: "display"
            case .captureWindow: "macwindow"
            case .captureScrolling: "arrow.up.and.down.text.horizontal"
            case .timer: "timer"
            case .checked: "checkmark.square.fill"
            case .unchecked: "square"
            case .recognizeText: "text.viewfinder"
            case .expand: "arrow.up.left.and.arrow.down.right"
            case .play: "play.fill"
            case .record, .recordingTab: "record.circle"
            case .recordGIF: "photo.stack"
            case .stop: "stop.fill"
            case .pause: "pause.fill"
            case .restart: "arrow.counterclockwise"
            case .discard: "trash"
            case .stopRecording: "stop.circle.fill"
            case .recordingOptions: "slider.vertical.3"
            case .microphone: "mic"
            case .microphoneOff: "mic.slash"
            case .computerAudio: "speaker.wave.2"
            case .computerAudioOff: "speaker.slash"
            case .clicks: "cursorarrow.rays"
            case .keystrokes, .shortcutsTab: "keyboard"
            case .generalTab: "gearshape"
            case .wallpaperTab: "photo"
            case .quickAccessTab: "rectangle.on.rectangle"
            case .screenshotsTab: "camera.viewfinder"
            case .annotateTab: "pencil.and.scribble"
            case .advancedTab: "gearshape.2"
            case .aboutTab: "info.circle"
            default: nil
            }
        }

        /// The SF Symbol to strike through, for a role that is off and has
        /// no symbol of its own for that.
        var struckSymbol: String? {
            switch self {
            case .keystrokesOff: Role.keystrokes.symbol
            default: nil
            }
        }
    }

    /// The glyph for `role` at `place`'s size and weight.
    static func image(_ role: Role, _ label: String, for place: Place = .toolbar) -> NSImage? {
        if let symbol = role.symbol {
            let image = image(symbol, label, for: place)
            image?.accessibilityDescription = label
            return image
        }
        if let symbol = role.struckSymbol { return image(symbol, label, for: place).map { struck($0, label, line: drawnSide(for: place) / 14) } }
        switch role {
        case .upload: return upload(label, for: place)
        case .camera, .recordVideo, .cameraOff:
            // Stroked as a symbol of the place's weight, as the glyphs beside it are.
            let stroke = symbolStroke(place.weight)
            return drawn(label, for: place, width: DrawnGlyph.cameraWidth) {
                $0.videoCamera(filled: role == .recordVideo, struck: role == .cameraOff, stroke: stroke)
            }
        default: break
        }
        return drawn(label, for: place) { glyph in
            switch role {
            case .text, .textPlain: glyph.letterA()
            case .redaction: glyph.checker()
            case .spotlight: glyph.spotlight()
            case .highlighter: glyph.highlighter()
            case .background: glyph.framedPicture()
            case .flip: glyph.flip()
            case .grip: glyph.grip()
            case .strokeSample: glyph.diagonal(width: 4)
            case .arrowTapered: glyph.taperedArrow()
            case .arrowStraight: glyph.straightArrow(double: false)
            case .arrowDouble: glyph.straightArrow(double: true)
            case .arrowCurved: glyph.curvedArrow()
            case .textRounded: glyph.letters("Aa", font: Typography.roundedGlyph)
            case .textMonospaced: glyph.letters("a_", font: Typography.monospacedGlyph)
            case .textRoundedBoxed: glyph.boxedLetter(in: CGRect(x: 0.5, y: 3, width: 17, height: 12), radius: 6)
            case .textMonospacedBoxed: glyph.boxedLetter(in: CGRect(x: 1.5, y: 1.5, width: 15, height: 15), radius: 0)
            case .textOutlined: glyph.outlinedA()
            case .textBoxed: glyph.boxedA()
            case .formRoundedRect: glyph.form(radius: 4)
            case .formRect: glyph.form(radius: 0)
            case .formEllipse: glyph.form(radius: nil)
            case .alignTopLeft: glyph.alignedCard(column: 0, row: 0)
            case .alignTop: glyph.alignedCard(column: 1, row: 0)
            case .alignTopRight: glyph.alignedCard(column: 2, row: 0)
            case .alignLeft: glyph.alignedCard(column: 0, row: 1)
            case .alignCenter: glyph.alignedCard(column: 1, row: 1)
            case .alignRight: glyph.alignedCard(column: 2, row: 1)
            case .alignBottomLeft: glyph.alignedCard(column: 0, row: 2)
            case .alignBottom: glyph.alignedCard(column: 1, row: 2)
            case .alignBottomRight: glyph.alignedCard(column: 2, row: 2)
            case .gifBadge: glyph.gifBadge()
            default: break
            }
        }
    }

    /// A diagonal stroke `width` points wide (2...12, the core's widths),
    /// for the stroke width pill and its menu.
    static func strokeSample(width: CGFloat, _ label: String, for place: Place = .toolbar) -> NSImage {
        drawn(label, for: place) { $0.diagonal(width: width) }
    }

    /// The side of a drawn glyph's square at `place`: as tall as an SF
    /// Symbol drawn there.
    static func drawnSide(for place: Place) -> CGFloat {
        let points = place.pointSize > 0 ? place.pointSize : NSFont.systemFontSize
        return (points * 18 / 14).rounded()
    }

    /// `image` with a line through it, from the upper left to the lower
    /// right, as SF Symbols strikes its own.
    private static func struck(_ image: NSImage, _ label: String, line: CGFloat) -> NSImage {
        // As tall as the line needs: a keyboard is low and wide.
        let side = max(image.size.height, image.size.width * 0.8)
        let struck = NSImage(size: NSSize(width: image.size.width, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            image.draw(in: CGRect(x: 0, y: (rect.height - image.size.height) / 2, width: image.size.width, height: image.size.height))
            let reach = (rect.height - line) / 2
            context.setLineCap(.round)
            // A gap on the upper side, so that the line is told from what it
            // crosses.
            for (mode, dx, dy) in [(CGBlendMode.clear, line * 0.7, line * 0.7), (.normal, 0, 0)] {
                context.setBlendMode(mode)
                context.setLineWidth(line)
                context.move(to: CGPoint(x: rect.midX - reach + dx, y: rect.midY + reach + dy))
                context.addLine(to: CGPoint(x: rect.midX + reach + dx, y: rect.midY - reach + dy))
                context.strokePath()
            }
            return true
        }
        struck.isTemplate = true
        struck.accessibilityDescription = label
        return struck
    }

    /// The upload glyph: the system's plain cloud, with an arrow of our own
    /// rising through its base, at `place`'s size and weight.
    private static func upload(_ label: String, for place: Place) -> NSImage? {
        guard let cloud = image("cloud", label, for: place) else { return nil }
        let points = place.pointSize > 0 ? place.pointSize : NSFont.systemFontSize
        let line = symbolStroke(place.weight) * points / 14
        let size = cloud.size
        // Room under the cloud for the arrow's tail.
        let tail = (size.height / 4).rounded()
        let glyph = NSImage(size: NSSize(width: size.width, height: size.height + tail), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            cloud.draw(in: CGRect(x: 0, y: tail, width: size.width, height: size.height))
            let tip = CGPoint(x: rect.midX, y: tail + size.height * 0.56), arm = size.height * 0.24
            let arrow = CGMutablePath()
            arrow.move(to: CGPoint(x: tip.x, y: line / 2))
            arrow.addLine(to: tip)
            arrow.move(to: CGPoint(x: tip.x - arm, y: tip.y - arm))
            arrow.addLine(to: tip)
            arrow.addLine(to: CGPoint(x: tip.x + arm, y: tip.y - arm))
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.black.cgColor)
            // A gap around the arrow, so that it is told from the cloud it crosses.
            for (mode, width) in [(CGBlendMode.clear, line * 2.4), (.normal, line)] {
                context.setBlendMode(mode)
                context.setLineWidth(width)
                context.addPath(arrow)
                context.strokePath()
            }
            return true
        }
        glyph.isTemplate = true
        glyph.accessibilityDescription = label
        return glyph
    }

    /// A glyph drawn here on a square 18 units high and `width` wide,
    /// scaled to the place.
    private static func drawn(_ label: String, for place: Place, width: CGFloat = 18, _ draw: @escaping (DrawnGlyph) -> Void) -> NSImage {
        let side = drawnSide(for: place)
        let image = NSImage(size: NSSize(width: (side * width / 18).rounded(), height: side), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            // Drawn on 18 units of height, scaled to the place, and centred across.
            let scale = rect.height / 18
            context.translateBy(x: (rect.width - width * scale) / 2, y: 0)
            context.scaleBy(x: scale, y: scale)
            draw(DrawnGlyph(context: context))
            context.restoreGState()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
    }
}

/// The glyphs drawn here, on an 18-point square (y down) with 2-point
/// strokes and round joins: the weight of a bold symbol at toolbar size.
private struct DrawnGlyph {
    let context: CGContext
    private let ink = NSColor.black.cgColor
    private static let stroke: CGFloat = 2

    init(context: CGContext) {
        self.context = context
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(Self.stroke)
        context.setStrokeColor(ink)
        context.setFillColor(ink)
    }

    private func stroke(_ path: CGPath, width: CGFloat = stroke) {
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    private func fill(_ path: CGPath, alpha: CGFloat = 1) {
        context.setFillColor(NSColor.black.withAlphaComponent(alpha).cgColor)
        context.addPath(path)
        context.fillPath()
        context.setFillColor(ink)
    }

    private func clear(_ draw: () -> Void) {
        context.saveGState()
        context.setBlendMode(.clear)
        draw()
        context.restoreGState()
    }

    private func polyline(_ points: [CGPoint], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        if closed { path.closeSubpath() }
        return path
    }

    private func letterPath(scale k: CGFloat = 1, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPath {
        let p = { (x: CGFloat, y: CGFloat) in CGPoint(x: 9 + (x - 9) * k + dx, y: 9 + (y - 9) * k + dy) }
        let path = CGMutablePath()
        path.addLines(between: [p(3.5, 15.5), p(9, 2.5), p(14.5, 15.5)])
        path.move(to: p(5.6, 11))
        path.addLine(to: p(12.4, 11))
        return path
    }

    /// A capital A of two strokes and a bar.
    func letterA() {
        stroke(letterPath())
    }

    /// An A drawn as an outline: a wide stroke with its middle cleared.
    func outlinedA() {
        let a = letterPath(scale: 0.85)
        stroke(a, width: 4.2)
        clear { stroke(a, width: 1.4) }
    }

    /// A white A on a solid rounded block.
    func boxedA() {
        fill(CGPath(roundedRect: CGRect(x: 1.5, y: 1.5, width: 15, height: 15), cornerWidth: 4, cornerHeight: 4, transform: nil))
        clear { stroke(letterPath(scale: 0.62), width: 1.8) }
    }

    /// Letters in a text style's own font, centred.
    func letters(_ text: String, font: NSFont) {
        let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        line.draw(at: CGPoint(x: 9 - line.size().width / 2, y: 9 - font.ascender + font.capHeight / 2))
    }

    /// A white A on a solid block of the given corners.
    func boxedLetter(in block: CGRect, radius: CGFloat) {
        fill(CGPath(roundedRect: block, cornerWidth: radius, cornerHeight: radius, transform: nil))
        clear { stroke(letterPath(scale: 0.55), width: 1.7) }
    }

    /// A shaft that bends over to a solid head.
    func curvedArrow() {
        let shaft = CGMutablePath()
        shaft.move(to: CGPoint(x: 15.5, y: 6))
        shaft.addQuadCurve(to: CGPoint(x: 5, y: 11), control: CGPoint(x: 5, y: 1))
        stroke(shaft, width: 2)
        let head = polyline([CGPoint(x: 5, y: 16.5), CGPoint(x: 1.5, y: 10), CGPoint(x: 8.5, y: 10)], closed: true)
        fill(head)
        stroke(head, width: 0.8)
    }

    /// A solid rounded badge with the letters GIF cut out of it, as wide as
    /// the square and two thirds as tall.
    func gifBadge() {
        fill(CGPath(roundedRect: CGRect(x: 0.5, y: 4, width: 17, height: 10), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
        let font = Typography.gifBadge
        let letters = NSAttributedString(string: "GIF", attributes: [.font: font, .foregroundColor: NSColor.black, .kern: 0.3])
        // The capitals centred in the badge (y down: the line's top, then its baseline).
        clear { letters.draw(at: CGPoint(x: 9 - letters.size().width / 2, y: 9 - font.ascender + font.capHeight / 2)) }
    }

    /// How wide the video camera's square is: wider than tall, as a camera is.
    static let cameraWidth: CGFloat = 22

    /// A video camera, a rounded body with a lens wedge, on a square
    /// `cameraWidth` wide and stroked `stroke` wide: outlined, or `filled`
    /// (the wedge then stands apart from the body), and `struck` through.
    func videoCamera(filled: Bool, struck: Bool, stroke width: CGFloat) {
        let left = (Self.cameraWidth - 16.2) / 2, right = left + 16.2
        let body = CGRect(x: left, y: 3.9, width: 12.2, height: 10.2)
        let wedgeStart = body.maxX + (filled ? width * 0.9 : 0)
        let wedge = polyline([CGPoint(x: wedgeStart, y: 7.3), CGPoint(x: right, y: 5.1), CGPoint(x: right, y: 12.9),
                              CGPoint(x: wedgeStart, y: 10.7)], closed: true)
        for part in [CGPath(roundedRect: body, cornerWidth: 2.6, cornerHeight: 2.6, transform: nil), wedge] {
            if filled { fill(part) }
            stroke(part, width: width)
        }
        guard struck else { return }
        // From the upper left to the lower right, with a gap on its upper
        // side, as the system strikes its own symbols.
        let centre = CGPoint(x: Self.cameraWidth / 2, y: 9), reach: CGFloat = 7
        let line = polyline([CGPoint(x: centre.x - reach, y: centre.y - reach), CGPoint(x: centre.x + reach, y: centre.y + reach)])
        context.saveGState()
        context.translateBy(x: width * 0.7, y: -width * 0.7)
        clear { stroke(line, width: width) }
        context.restoreGState()
        stroke(line, width: width)
    }

    /// A 3 x 3 checker in a rounded square.
    func checker() {
        let frame = CGRect(x: 2.5, y: 2.5, width: 13, height: 13)
        let rounded = CGPath(roundedRect: frame, cornerWidth: 3, cornerHeight: 3, transform: nil)
        context.saveGState()
        context.addPath(rounded)
        context.clip()
        let cell = frame.width / 3
        for row in 0..<3 {
            for column in 0..<3 where (row + column) % 2 == 0 {
                context.fill(CGRect(x: frame.minX + CGFloat(column) * cell, y: frame.minY + CGFloat(row) * cell, width: cell, height: cell))
            }
        }
        context.restoreGState()
        stroke(rounded)
    }

    /// A small rounded rectangle, clear, inside a larger shaded one.
    func spotlight() {
        let outer = CGPath(roundedRect: CGRect(x: 1.5, y: 3, width: 15, height: 12), cornerWidth: 3, cornerHeight: 3, transform: nil)
        let inner = CGPath(roundedRect: CGRect(x: 5.5, y: 6.5, width: 7, height: 5), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil)
        fill(outer, alpha: 0.35)
        clear { fill(inner) }
        stroke(outer, width: 1.5)
        stroke(inner)
    }

    /// A marker smear with a capital A over it.
    func highlighter() {
        let smear = CGMutablePath()
        smear.addRoundedRect(in: CGRect(x: 1, y: 10.5, width: 16, height: 5.5), cornerWidth: 2.5, cornerHeight: 2.5)
        fill(smear, alpha: 0.4)
        stroke(letterPath(scale: 0.78, dy: -1.2))
    }

    /// A picture (hills and a sun) in a frame.
    func framedPicture() {
        stroke(CGPath(roundedRect: CGRect(x: 2, y: 2.5, width: 14, height: 13), cornerWidth: 3, cornerHeight: 3, transform: nil))
        stroke(polyline([CGPoint(x: 4.5, y: 13), CGPoint(x: 8, y: 9), CGPoint(x: 10.5, y: 11.5), CGPoint(x: 13.5, y: 8)]))
        fill(CGPath(ellipseIn: CGRect(x: 5, y: 5, width: 2.6, height: 2.6), transform: nil))
    }

    /// Two mirrored triangles about a dashed axis.
    func flip() {
        context.saveGState()
        context.setLineDash(phase: 0, lengths: [1.6, 2])
        stroke(polyline([CGPoint(x: 9, y: 1.5), CGPoint(x: 9, y: 16.5)]), width: 1.4)
        context.restoreGState()
        stroke(polyline([CGPoint(x: 6.5, y: 4), CGPoint(x: 6.5, y: 14), CGPoint(x: 1.5, y: 14)], closed: true), width: 1.6)
        fill(polyline([CGPoint(x: 11.5, y: 4), CGPoint(x: 11.5, y: 14), CGPoint(x: 16.5, y: 14)], closed: true))
    }

    /// Three short grip lines.
    func grip() {
        for x in [5.5, 9, 12.5] as [CGFloat] {
            stroke(polyline([CGPoint(x: x, y: 5), CGPoint(x: x, y: 13)]), width: 1.6)
        }
    }

    /// A diagonal stroke as wide as `width` points would be drawn, scaled
    /// into the square (2 points stays 2, 12 becomes 7).
    func diagonal(width: CGFloat) {
        let w = 1.5 + (min(max(width, 2), 12) - 2) * 0.55
        stroke(polyline([CGPoint(x: 3.5, y: 14.5), CGPoint(x: 14.5, y: 3.5)]), width: w)
    }

    /// The tapered arrow: thin at the tail, widening into a solid head.
    func taperedArrow() {
        let tail = CGPoint(x: 15, y: 3), tip = CGPoint(x: 3, y: 15)
        let length = hypot(tip.x - tail.x, tip.y - tail.y)
        let u = CGPoint(x: (tip.x - tail.x) / length, y: (tip.y - tail.y) / length)
        let n = CGPoint(x: -u.y, y: u.x)
        let base = CGPoint(x: tip.x - u.x * 7, y: tip.y - u.y * 7)
        let at = { (p: CGPoint, half: CGFloat) in CGPoint(x: p.x + n.x * half, y: p.y + n.y * half) }
        let body = polyline([at(tail, 0.5), at(base, 1.4), at(base, 4), tip, at(base, -4), at(base, -1.4), at(tail, -0.5)], closed: true)
        fill(body)
        stroke(body, width: 0.8)
    }

    /// An even shaft with a solid head; `double` puts one at each end.
    func straightArrow(double: Bool) {
        let a = CGPoint(x: 15, y: 3), b = CGPoint(x: 3, y: 15)
        let head: CGFloat = 5.5, half: CGFloat = 3.6
        let length = hypot(b.x - a.x, b.y - a.y)
        let u = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let n = CGPoint(x: -u.y, y: u.x)
        func headPath(tip: CGPoint, direction d: CGFloat) -> CGPath {
            let base = CGPoint(x: tip.x - u.x * head * d, y: tip.y - u.y * head * d)
            return polyline([tip, CGPoint(x: base.x + n.x * half, y: base.y + n.y * half),
                             CGPoint(x: base.x - n.x * half, y: base.y - n.y * half)], closed: true)
        }
        let start = double ? CGPoint(x: a.x + u.x * head, y: a.y + u.y * head) : a
        let end = CGPoint(x: b.x - u.x * head, y: b.y - u.y * head)
        stroke(polyline([start, end]))
        let tipHead = headPath(tip: b, direction: 1)
        fill(tipHead)
        stroke(tipHead, width: 1)
        if double {
            let tailHead = headPath(tip: a, direction: -1)
            fill(tailHead)
            stroke(tailHead, width: 1)
        }
    }

    /// A small solid card inside a frame, at `column` and `row` (0...2) of
    /// the frame's free space: the Background panel's alignment.
    func alignedCard(column: Int, row: Int) {
        let frame = CGRect(x: 1.5, y: 1.5, width: 15, height: 15)
        stroke(CGPath(roundedRect: frame, cornerWidth: 3, cornerHeight: 3, transform: nil), width: 1.5)
        let card: CGFloat = 5, inset: CGFloat = 2.5
        let travel = frame.width - 2 * inset - card
        let origin = CGPoint(x: frame.minX + inset + travel * CGFloat(column) / 2, y: frame.minY + inset + travel * CGFloat(row) / 2)
        fill(CGPath(roundedRect: CGRect(origin: origin, size: CGSize(width: card, height: card)), cornerWidth: 1.5,
                    cornerHeight: 1.5, transform: nil))
    }

    /// A spotlight form: a rectangle with corners of `radius`, or an
    /// ellipse when nil.
    func form(radius: CGFloat?) {
        let frame = CGRect(x: 2, y: 4, width: 14, height: 10)
        if let radius {
            stroke(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        } else {
            stroke(CGPath(ellipseIn: frame, transform: nil))
        }
    }
}
