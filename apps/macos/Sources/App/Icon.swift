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
        /// The same in the menu bar item's own menu, where they are larger.
        case statusMenu
        /// The app's item in the menu bar.
        case menuBar
        /// A button that floats over the screen by itself.
        case floating
        /// The tabs of the settings window.
        case tab
        /// Leads a notice or an empty pane.
        case mode
        /// Above a mode's name in the capture panels.
        case modeButton
        /// In the outlined square of a capture panel's whole-screen button.
        case boxed
        /// The controls of a recording: the round ones, and those with no ring.
        case controlRing, control
        /// The small chevron after a pill's content in the editor's bars.
        case chevron
        /// The same, smaller, at the end of a pill in the editor's bars.
        case barChevron
        /// The rectangle and ellipse tools, whose symbols run larger than the others'.
        case shapeTool
        /// In the dashed tile that adds a picture.
        case swatchPlus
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
            case .modeButton: 14
            case .boxed: 9
            case .controlRing: 16
            case .control: 13
            // As tall as the app's own glyph there.
            case .menuBar: 15
            case .floating: 12
            case .statusMenu: 15.4
            case .menu, .tab: 0
            case .chevron: 9
            case .barChevron: 7
            case .swatchPlus: 10
            case .shapeTool: 11
            case .gridCell: 15
            case .listRow: 16
            case .cardStatus: 14
            case .uploadCancel: 8
            case .paneHero: 32
            case .paneNote: 11
            }
        }

        var weight: NSFont.Weight {
            switch self {
            case .shapeTool: .heavy
            case .toolbar, .card, .chevron, .barChevron, .swatchPlus, .mode, .boxed: .bold
            case .modeButton, .controlRing: .semibold
            case .control: .bold
            // Beside regular-weight text a bold glyph shouts; one step lighter.
            case .menu, .menuBar, .tab: .semibold
            // At this size its strokes are as wide as those of the glyphs drawn here.
            case .statusMenu: .medium
            case .floating: .semibold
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
        // Wider or taller than the round symbols of the same size: brought to
        // about the same 16 points.
        let menuSizes: [String: CGFloat] = ["eye.slash": 12, "macwindow": 13.5, "square.stack": 13]
        if place == .statusMenu, let points = menuSizes[symbol] { return image(symbol, label, points: points, weight: .semibold) }
        return image(symbol, label, points: place.pointSize, weight: weight ?? place.weight)
    }

    private static func image(_ symbol: String, _ label: String, points: CGFloat, weight: NSFont.Weight) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: points, weight: weight)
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
        // what the redaction tool draws, beside its own checker
        case secureBlur, smoothBlur, blackOut
        // options
        case chevronDown, chevronUp, strokeSample, arrowTapered, arrowStraight, arrowDouble, arrowCurved, arrowFancy, textPlain, textRounded, textMonospaced,
             textOutlined, textBoxed, textRoundedBoxed, textMonospacedBoxed,
             formRoundedRect, formRect, formEllipse, swap, rotate, flip
        // actions
        case share, pin, copy, upload, undo, redo, close, save, grip
        // the editor's bottom bar, filled as its other glyphs are
        case barPin, barCopy, barUpload, dragGrip
        // a card's corner buttons, filled so that they read when small
        case cardClose, cardPin, cardAnnotate, cardUpload, cardTrim, cardPreview
        // a part of a recording that is shown larger
        case zoom
        // how a scrolling capture is done
        case help
        // done: a card's Copy, or an upload whose link is copied
        case done
        // where uploads go (Settings › Cloud), and a failure there
        case googleDrive, failure
        // the open padlock locks, the closed one unlocks: the editor's, then a
        // pinned image's; and the page on its handle
        case padlockOpen, padlockClosed, pinOpen, pinLocked, file
        // the Background panel: add
        case plus
        // capture modes and their panels
        case captureArea, captureFullscreen, captureWindow, captureScrolling, timer, recognizeText, expand,
             modeFullscreen, modeScrolling, modeText,
             checked, unchecked
        // a recording, and what can be done with one in progress; the record bar's options
        case controlStop, controlPause, controlResume
        case play, record, recordVideo, recordGIF, gifBadge, stop, pause, restart, discard, stopRecording, recordingOptions
        // where its sound comes from, on and off
        case microphone, microphoneOff, computerAudio, computerAudioOff
        // what is put into its picture, on and off
        case camera, cameraOff, clicks, keystrokes, keystrokesOff
        // the menu bar item's menu
        case previousArea, openFile, pinFile
        // the settings window's tabs
        case generalTab, wallpaperTab, shortcutsTab, quickAccessTab, recordingTab, screenshotsTab, annotateTab, cloudTab,
             advancedTab, aboutTab

        /// The SF Symbol for the role, where one fits; nil where the glyph
        /// is drawn here. Never one the system keeps for its own services
        /// (its `symbol_restrictions.strings`).
        var symbol: String? {
            switch self {
            case .crop: "crop"
            case .smoothBlur: "drop.fill"
            case .blackOut: "moon.fill"
            case .addScreenshot: "photo.badge.plus.fill"
            case .move: "cursorarrow"
            case .rectangle: "square"
            case .filledRectangle: "square.fill"
            case .ellipse: "circle"
            case .line: "line.diagonal"
            case .arrow: "arrow.down.left"
            case .counter: "1.circle.fill"
            case .chevronDown: "chevron.down"
            case .chevronUp: "chevron.up"
            case .swap: "arrow.left.and.right"
            case .rotate: "rotate.left.fill"
            case .share: "square.and.arrow.up"
            case .pin: "pin"
            case .copy: "doc.on.doc"
            case .done: "checkmark"
            case .zoom: "plus.magnifyingglass"
            case .help: "questionmark"
            case .cloudTab: "cloud.fill"
            case .failure: "exclamationmark.triangle.fill"
            case .undo: "arrow.uturn.backward"
            case .redo: "arrow.uturn.forward"
            case .close, .cardClose: "xmark"
            case .cardTrim: "scissors"
            case .cardPreview: "eye"
            case .save: "square.and.arrow.down"
            case .padlockOpen: "lock.open"
            case .padlockClosed: "lock"
            case .pinOpen: "lock.open.fill"
            case .pinLocked: "lock.fill"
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
            case .controlStop: "stop.circle"
            case .controlPause: "pause.circle"
            case .controlResume: "play.circle"
            case .play: "play.fill"
            case .record: "record.circle"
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
            case .keystrokes: "command.square"
            case .shortcutsTab: "command.square.fill"
            case .generalTab: "gearshape.fill"
            case .wallpaperTab: "square.on.square.fill"
            case .quickAccessTab: "filemenu.and.cursorarrow"
            case .screenshotsTab: "camera.fill"
            case .annotateTab: "highlighter"
            case .advancedTab: "wrench.and.screwdriver.fill"
            case .aboutTab: "info.circle.fill"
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
            let image = switch (role, place) {
            case (.cardClose, _): image(symbol, label, points: 8, weight: .heavy)
            // Smaller than the symbols beside it at the same size.
            case (.captureArea, .modeButton): image(symbol, label, points: place.pointSize + 2, weight: place.weight)
            default: image(symbol, label, for: place)
            }
            image?.accessibilityDescription = label
            return image
        }
        if let symbol = role.struckSymbol { return image(symbol, label, for: place).map { struck($0, label, line: drawnSide(for: place) / 14) } }
        switch role {
        case .googleDrive: return googleDrive(label, side: points(at: place) * 1.25)
        case .secureBlur: return lockedDrop(label, points: points(at: place), weight: place.weight)
        case .upload: return upload("cloud", label, points: points(at: place), weight: place.weight)
        // Filled and small: a point under the outlined ones beside them.
        case .cardUpload: return upload("cloud.fill", label, points: 9, weight: .bold)
        case .cardPin: return tilted("pin.fill", label, points: 8.5)
        case .pinFile: return tilted("pin", label, points: points(at: place), weight: place.weight)
        case .barPin: return tilted("pin.fill", label, points: points(at: place))
        case .barUpload: return upload("cloud.fill", label, points: points(at: place) + 1, weight: place.weight)
        case .camera, .recordVideo, .cameraOff, .recordingTab:
            // Stroked as a symbol of the place's weight, as the glyphs beside it are.
            let stroke = symbolStroke(place.weight)
            return drawn(label, for: place, width: DrawnGlyph.cameraWidth) {
                $0.videoCamera(filled: role == .recordVideo || role == .recordingTab, struck: role == .cameraOff, stroke: stroke)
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
            case .dragGrip: glyph.dragGrip()
            case .barCopy: glyph.pages()
            case .draw: glyph.pencil()
            case .cardAnnotate: glyph.marker()
            case .openFile: glyph.pen()
            case .previousArea: glyph.dottedReturn()
            case .strokeSample: glyph.diagonal(width: 4)
            case .arrowTapered: glyph.taperedArrow()
            case .arrowFancy: glyph.taperedArrow(sweep: 2)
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
            case .gifBadge: glyph.gifBadge()
            case .modeScrolling: glyph.scrollArrow()
            case .modeFullscreen: glyph.display()
            case .expand: glyph.expand()
            case .modeText: glyph.letters("Aa", font: Typography.textModeGlyph)
            default: break
            }
        }
    }

    /// `image` in the middle of a square, so that a menu's titles start at one
    /// place and its rows are as high as the square asks for.
    static func centred(_ image: NSImage, side: CGFloat) -> NSImage {
        let square = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            image.draw(in: CGRect(x: rect.midX - image.size.width / 2, y: rect.midY - image.size.height / 2,
                                  width: image.size.width, height: image.size.height))
            return true
        }
        square.isTemplate = image.isTemplate
        square.accessibilityDescription = image.accessibilityDescription
        return square
    }

    /// A diagonal stroke `width` points wide (1...25, the core's widths),
    /// for the stroke width pill and its menu.
    static func strokeSample(width: CGFloat, _ label: String, for place: Place = .toolbar) -> NSImage {
        drawn(label, for: place) { $0.diagonal(width: width) }
    }

    /// The side of a drawn glyph's square at `place`: as tall as an SF
    /// Symbol drawn there.
    static func drawnSide(for place: Place) -> CGFloat {
        // Our glyphs fill their square, and the symbols do not.
        place == .statusMenu ? 17 : (points(at: place) * 18 / 14).rounded()
    }

    private static func points(at place: Place) -> CGFloat {
        place.pointSize > 0 ? place.pointSize : NSFont.systemFontSize
    }

    /// `symbol` leaning to the right by an eighth of a turn, as a pin stuck in
    /// at a slant.
    private static func tilted(_ symbol: String, _ label: String, points: CGFloat, weight: NSFont.Weight = .bold) -> NSImage? {
        guard let upright = image(symbol, label, points: points, weight: weight) else { return nil }
        let side = ceil(hypot(upright.size.width, upright.size.height) * 0.8)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.translateBy(x: rect.midX, y: rect.midY)
            context.rotate(by: -.pi / 4)
            upright.draw(in: CGRect(x: -upright.size.width / 2, y: -upright.size.height / 2, width: upright.size.width, height: upright.size.height))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = label
        return image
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

    /// Google's own logo in its own colours, which its rules ask to leave as
    /// it is.
    private static func googleDrive(_ label: String, side: CGFloat) -> NSImage? {
        guard let logo = NSImage(named: "GoogleDrive")?.copy() as? NSImage else { return nil }
        logo.size = NSSize(width: side, height: side)
        logo.isTemplate = false
        logo.accessibilityDescription = label
        return logo
    }

    /// The upload glyph: the system's plain cloud, outlined or filled, with an
    /// arrow of our own: rising through the outline's base, or cut out of the
    /// filled one.
    private static func upload(_ symbol: String, _ label: String, points: CGFloat, weight: NSFont.Weight) -> NSImage? {
        guard let cloud = image(symbol, label, points: points, weight: weight) else { return nil }
        let line = symbolStroke(weight) * points / 14
        if symbol.hasSuffix(".fill") { return cutArrow(from: cloud, label, line: line) }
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

    /// A drop with a small lock cut into its lower right.
    private static func lockedDrop(_ label: String, points: CGFloat, weight: NSFont.Weight) -> NSImage? {
        guard let drop = image("drop.fill", label, points: points, weight: weight),
              let lock = image("lock.fill", label, points: points * 0.55, weight: .bold) else { return nil }
        let reach = (lock.size.width * 0.35).rounded(), gap = points / 14
        let glyph = NSImage(size: NSSize(width: drop.size.width + reach, height: drop.size.height), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            drop.draw(in: CGRect(origin: .zero, size: drop.size))
            let place = CGRect(x: rect.maxX - lock.size.width, y: 0, width: lock.size.width, height: lock.size.height)
            context.setBlendMode(.clear)
            context.addPath(CGPath(roundedRect: place.insetBy(dx: -gap, dy: -gap), cornerWidth: gap * 2, cornerHeight: gap * 2, transform: nil))
            context.fillPath()
            context.setBlendMode(.normal)
            lock.draw(in: place)
            return true
        }
        glyph.isTemplate = true
        glyph.accessibilityDescription = label
        return glyph
    }

    private static func cutArrow(from cloud: NSImage, _ label: String, line: CGFloat) -> NSImage {
        let size = cloud.size
        let glyph = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            cloud.draw(in: rect)
            let tip = CGPoint(x: rect.midX, y: size.height * 0.66), arm = size.height * 0.19
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setBlendMode(.clear)
            context.setLineWidth(line)
            context.move(to: CGPoint(x: tip.x, y: size.height * 0.2))
            context.addLine(to: tip)
            context.move(to: CGPoint(x: tip.x - arm, y: tip.y - arm))
            context.addLine(to: tip)
            context.addLine(to: CGPoint(x: tip.x + arm, y: tip.y - arm))
            context.strokePath()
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
        stroke(letterPath(scale: 0.88), width: 2.3)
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

    /// A shaft that bends over to an open head.
    func curvedArrow() {
        let shaft = CGMutablePath()
        shaft.move(to: CGPoint(x: 15.5, y: 6))
        shaft.addQuadCurve(to: CGPoint(x: 5, y: 11), control: CGPoint(x: 5, y: 1))
        stroke(shaft, width: 2)
        stroke(polyline([CGPoint(x: 1, y: 7.5), CGPoint(x: 5, y: 12), CGPoint(x: 9, y: 7.5)]), width: 2)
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

    /// A display with a solid lower edge, on its foot.
    func display() {
        let screen = CGRect(x: 1.5, y: 2.6, width: 15, height: 10.8)
        stroke(CGPath(roundedRect: screen, cornerWidth: 1.6, cornerHeight: 1.6, transform: nil), width: 1.6)
        fill(CGPath(rect: CGRect(x: 1.6, y: 10.4, width: 14.8, height: 2.6), transform: nil))
        fill(polyline([CGPoint(x: 7.2, y: 13), CGPoint(x: 10.8, y: 13), CGPoint(x: 12, y: 16.4), CGPoint(x: 6, y: 16.4)], closed: true))
    }

    /// Two short arrows, to the upper left and to the lower right corner.
    func expand() {
        for (corner, way) in [(CGPoint(x: 1.6, y: 1.6), 1), (CGPoint(x: 16.4, y: 16.4), -1)] as [(CGPoint, CGFloat)] {
            stroke(polyline([corner, CGPoint(x: corner.x + 5.2 * way, y: corner.y + 5.2 * way)]), width: 2.4)
            let head = polyline([corner, CGPoint(x: corner.x + 4.8 * way, y: corner.y), CGPoint(x: corner.x, y: corner.y + 4.8 * way)], closed: true)
            fill(head)
            stroke(head, width: 1.6)
        }
    }

    /// An arrow down, a fainter dot over its tail.
    func scrollArrow() {
        fill(CGPath(ellipseIn: CGRect(x: 8, y: 1.6, width: 2, height: 2.8), transform: nil), alpha: 0.45)
        stroke(polyline([CGPoint(x: 9, y: 6.4), CGPoint(x: 9, y: 16)]), width: 1.9)
        stroke(polyline([CGPoint(x: 4.8, y: 12), CGPoint(x: 9, y: 16.2), CGPoint(x: 13.2, y: 12)]), width: 1.9)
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

    /// A short filled marker, its nib to the lower left, with the wood
    /// between the two left open.
    func marker() {
        context.saveGState()
        context.translateBy(x: 9, y: 9)
        context.rotate(by: .pi / 4)
        context.scaleBy(x: 0.82, y: 0.82)
        // Upright, nib down; the square is turned under it.
        fill(CGPath(roundedRect: CGRect(x: -3.6, y: -9, width: 7.2, height: 9.4), cornerWidth: 1.4, cornerHeight: 1.4, transform: nil))
        let cone = polyline([CGPoint(x: -3, y: 1.6), CGPoint(x: 3, y: 1.6), CGPoint(x: 0, y: 8.6)], closed: true)
        stroke(cone, width: 1.2)
        fill(polyline([CGPoint(x: -1.6, y: 5), CGPoint(x: 1.6, y: 5), CGPoint(x: 0, y: 8.8)], closed: true))
        context.restoreGState()
    }

    /// A 4 x 4 checker of two shades in a rounded square.
    func checker() {
        let frame = CGRect(x: 2.4, y: 2.4, width: 13.2, height: 13.2)
        let rounded = CGPath(roundedRect: frame, cornerWidth: 2.6, cornerHeight: 2.6, transform: nil)
        fill(rounded, alpha: 0.45)
        context.saveGState()
        context.addPath(rounded)
        context.clip()
        let cell = frame.width / 4
        for row in 0..<4 {
            for column in 0..<4 where (row + column) % 2 == 0 {
                context.fill(CGRect(x: frame.minX + CGFloat(column) * cell, y: frame.minY + CGFloat(row) * cell, width: cell, height: cell))
            }
        }
        context.restoreGState()
    }

    /// A small rounded rectangle, clear, inside a larger shaded one.
    func spotlight() {
        let outer = CGPath(roundedRect: CGRect(x: 0.8, y: 2.6, width: 16.4, height: 12.4), cornerWidth: 1.8, cornerHeight: 1.8, transform: nil)
        let inner = CGPath(roundedRect: CGRect(x: 4, y: 5.4, width: 8.4, height: 5.4), cornerWidth: 0.6, cornerHeight: 0.6, transform: nil)
        fill(outer, alpha: 0.4)
        clear { fill(inner) }
        stroke(outer, width: 1.3)
        stroke(inner, width: 1.6)
    }

    /// A marker's smear of three strokes, a capital A cut out of it.
    func highlighter() {
        for band in [CGRect(x: 3.4, y: 2.4, width: 11.6, height: 5), CGRect(x: 0.8, y: 6, width: 16.4, height: 6), CGRect(x: 2.6, y: 10.6, width: 12.2, height: 5)] {
            fill(CGPath(roundedRect: band, cornerWidth: 2.2, cornerHeight: 2.2, transform: nil))
        }
        clear { stroke(letterPath(scale: 0.52), width: 1.9) }
    }

    /// A stubby outlined pencil, its nib to the lower left.
    func pencil() {
        context.saveGState()
        context.translateBy(x: 9, y: 9)
        context.rotate(by: .pi / 4)
        let side: CGFloat = 2.7
        stroke(polyline([CGPoint(x: -side, y: -7), CGPoint(x: side, y: -7), CGPoint(x: side, y: 3.2), CGPoint(x: 0, y: 7.6),
                         CGPoint(x: -side, y: 3.2)], closed: true), width: 1.9)
        stroke(polyline([CGPoint(x: -side, y: -3.4), CGPoint(x: side, y: -3.4)]), width: 1.7)
        fill(polyline([CGPoint(x: -1.6, y: 5), CGPoint(x: 1.6, y: 5), CGPoint(x: 0, y: 8)], closed: true))
        context.restoreGState()
    }

    /// A broad pen at a slant, only its tip filled.
    func pen() {
        context.saveGState()
        context.translateBy(x: 9, y: 9)
        context.rotate(by: .pi / 4)
        let side: CGFloat = 3.7
        stroke(polyline([CGPoint(x: -side, y: -8.2), CGPoint(x: side, y: -8.2), CGPoint(x: side, y: 1.6), CGPoint(x: 0, y: 10),
                         CGPoint(x: -side, y: 1.6)], closed: true), width: 1.6)
        stroke(polyline([CGPoint(x: -side, y: 1.6), CGPoint(x: side, y: 1.6)]), width: 1.5)
        fill(polyline([CGPoint(x: -1.9, y: 5.8), CGPoint(x: 1.9, y: 5.8), CGPoint(x: 0, y: 10)], closed: true))
        context.restoreGState()
    }

    /// Round again: the way back drawn whole, the way there in dots.
    func dottedReturn() {
        let centre = CGPoint(x: 9, y: 9.8), radius: CGFloat = 7.2
        let arc = CGMutablePath()
        arc.addArc(center: centre, radius: radius, startAngle: .pi * 0.48, endAngle: .pi * 1.62, clockwise: false)
        stroke(arc, width: 1.6)
        for turn in [-0.13, 0.03, 0.19, 0.34] as [CGFloat] {
            let dot = CGPoint(x: centre.x + radius * cos(turn * .pi), y: centre.y + radius * sin(turn * .pi))
            fill(CGPath(ellipseIn: CGRect(x: dot.x - 0.8, y: dot.y - 0.8, width: 1.6, height: 1.6), transform: nil))
        }
        let tip = arc.currentPoint
        stroke(polyline([CGPoint(x: tip.x - 1.6, y: tip.y - 3), tip, CGPoint(x: tip.x - 2.6, y: tip.y + 2.4)]), width: 1.6)
    }

    /// Two pages: the one in front solid, its corner folded over, the one
    /// behind fainter.
    func pages() {
        fill(CGPath(roundedRect: CGRect(x: 1.4, y: 4.6, width: 10.6, height: 12), cornerWidth: 2.2, cornerHeight: 2.2, transform: nil), alpha: 0.55)
        let page = CGMutablePath()
        page.move(to: CGPoint(x: 7.4, y: 1.4))
        page.addLine(to: CGPoint(x: 11.6, y: 1.4))
        page.addLine(to: CGPoint(x: 16.6, y: 6.4))
        page.addArc(tangent1End: CGPoint(x: 16.6, y: 13.6), tangent2End: CGPoint(x: 5.2, y: 13.6), radius: 2.2)
        page.addArc(tangent1End: CGPoint(x: 5.2, y: 13.6), tangent2End: CGPoint(x: 5.2, y: 1.4), radius: 2.2)
        page.addArc(tangent1End: CGPoint(x: 5.2, y: 1.4), tangent2End: CGPoint(x: 11.6, y: 1.4), radius: 2.2)
        page.closeSubpath()
        clear { stroke(page, width: 2) }
        fill(page)
        clear { stroke(polyline([CGPoint(x: 11.2, y: 1), CGPoint(x: 11.2, y: 6.8), CGPoint(x: 17, y: 6.8)]), width: 1.1) }
    }

    /// Three short level lines, faint: what is dragged by it.
    func dragGrip() {
        for y in [5, 9, 13] as [CGFloat] {
            fill(CGPath(rect: CGRect(x: 5.2, y: y - 0.55, width: 7.6, height: 1.1), transform: nil), alpha: 0.55)
        }
    }

    /// A picture (hills and a sun) in a frame.
    func framedPicture() {
        stroke(CGPath(roundedRect: CGRect(x: 1.2, y: 1.8, width: 15.6, height: 14.4), cornerWidth: 3.4, cornerHeight: 3.4, transform: nil), width: 1.5)
        fill(CGPath(roundedRect: CGRect(x: 4, y: 4.6, width: 10, height: 8.8), cornerWidth: 1.4, cornerHeight: 1.4, transform: nil))
        clear {
            fill(CGPath(ellipseIn: CGRect(x: 5.4, y: 6, width: 2.2, height: 2.2), transform: nil))
            stroke(polyline([CGPoint(x: 5, y: 12), CGPoint(x: 7.4, y: 9.8), CGPoint(x: 8.8, y: 11), CGPoint(x: 11, y: 8.6), CGPoint(x: 13.2, y: 11)]), width: 1)
        }
    }

    /// Two solid mirrored triangles, a two-headed arrow over them.
    func flip() {
        for way in [-1, 1] as [CGFloat] {
            let triangle = polyline([CGPoint(x: 9 + way * 1.7, y: 6.8), CGPoint(x: 9 + way * 1.7, y: 16), CGPoint(x: 9 + way * 7, y: 16)], closed: true)
            fill(triangle)
            stroke(triangle, width: 1)
            stroke(polyline([CGPoint(x: 9 + way * 4.4, y: 1), CGPoint(x: 9 + way * 6.4, y: 3), CGPoint(x: 9 + way * 4.4, y: 5)]), width: 1.3)
        }
        stroke(polyline([CGPoint(x: 3, y: 3), CGPoint(x: 15, y: 3)]), width: 1.3)
    }

    /// Three short grip lines.
    func grip() {
        for x in [5.5, 9, 12.5] as [CGFloat] {
            stroke(polyline([CGPoint(x: x, y: 5), CGPoint(x: x, y: 13)]), width: 1.6)
        }
    }

    /// A diagonal stroke as wide as `width` points would be drawn, scaled
    /// into the square (1 point is a hairline, 25 becomes 6.5).
    func diagonal(width: CGFloat) {
        let w = 1.2 + (min(max(width, 1), 25) - 1) * 0.22
        stroke(polyline([CGPoint(x: 3.5, y: 14.5), CGPoint(x: 14.5, y: 3.5)]), width: w)
    }

    /// The tapered arrow: thin at the tail, widening into a solid head whose
    /// barbs reach `sweep` back past its base.
    func taperedArrow(sweep: CGFloat = 0) {
        let tail = CGPoint(x: 15, y: 3), tip = CGPoint(x: 3, y: 15)
        let length = hypot(tip.x - tail.x, tip.y - tail.y)
        let u = CGPoint(x: (tip.x - tail.x) / length, y: (tip.y - tail.y) / length)
        let n = CGPoint(x: -u.y, y: u.x)
        let base = CGPoint(x: tip.x - u.x * 7, y: tip.y - u.y * 7)
        let at = { (p: CGPoint, half: CGFloat) in CGPoint(x: p.x + n.x * half, y: p.y + n.y * half) }
        let barb = CGPoint(x: base.x - u.x * sweep, y: base.y - u.y * sweep)
        let body = polyline([at(tail, 0.5), at(base, 1.4), at(barb, 4), tip, at(barb, -4), at(base, -1.4), at(tail, -0.5)], closed: true)
        fill(body)
        stroke(body, width: 0.8)
    }

    /// An even shaft with a solid head, or with an open head at each end.
    func straightArrow(double: Bool) {
        let a = CGPoint(x: 15, y: 3), b = CGPoint(x: 3, y: 15)
        if double {
            stroke(polyline([a, b]), width: 2)
            stroke(polyline([CGPoint(x: 9.5, y: 3), a, CGPoint(x: 15, y: 8.5)]), width: 2)
            stroke(polyline([CGPoint(x: 3, y: 9.5), b, CGPoint(x: 8.5, y: 15)]), width: 2)
            return
        }
        stroke(polyline([a, CGPoint(x: 6.9, y: 11.1)]))
        let head = polyline([b, CGPoint(x: 4.3, y: 8.6), CGPoint(x: 9.4, y: 13.7)], closed: true)
        fill(head)
        stroke(head, width: 1)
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
