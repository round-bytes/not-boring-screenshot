import AppKit

/// How the question for a capture's name ended.
struct NameAnswer: Equatable {
    /// nil keeps the name it has.
    var name: String?
    /// The capture is being saved right now, which is why the question ended.
    var isBeingSaved = false
}

/// Asks for the name of a new capture.
@MainActor
protocol NamePrompting: AnyObject {
    /// Asks, without waiting: `answer` is called once, later, unless the
    /// question is cancelled.
    func ask(_ capture: Capture, suggested: String, answer: @escaping (NameAnswer) -> Void)
    func isAsking(for id: UUID) -> Bool
    /// Takes what is typed as the answer. nil: whichever capture is asked about.
    func finish(_ id: UUID?, isSaving: Bool)
    /// Ends the question with no answer.
    func cancel(_ id: UUID)
}

/// Shows the question in a small panel beside the capture's thumbnail.
@MainActor
final class NamePromptController: NamePrompting {
    private(set) var panel: NamePromptPanel?
    private var question: (id: UUID, answer: (NameAnswer) -> Void)?
    private let place: (Capture, CGSize) -> CGRect
    /// Hears of every question that ended, answered or not.
    var onEnd: ((UUID) -> Void)?

    /// `place` says where a panel of a size goes for a capture.
    init(place: @escaping (Capture, CGSize) -> CGRect) {
        self.place = place
    }

    func ask(_ capture: Capture, suggested: String, answer: @escaping (NameAnswer) -> Void) {
        finish(nil, isSaving: false)
        let panel = NamePromptPanel(name: suggested)
        panel.onDone = { [weak self] in self?.finish(capture.id, isSaving: false) }
        panel.onKeep = { [weak self] in self?.end(NameAnswer()) }
        panel.place(place(capture, panel.frame.size))
        self.panel = panel
        question = (capture.id, answer)
        ScreenPresence.orderFront(panel)
        ScreenPresence.makeKey(panel)
        panel.selectName()
    }

    func isAsking(for id: UUID) -> Bool { question?.id == id }

    func finish(_ id: UUID?, isSaving: Bool) {
        guard let question, id == nil || id == question.id else { return }
        end(NameAnswer(name: panel.flatMap { NameTemplate.fileName(typed: $0.field.stringValue) }, isBeingSaved: isSaving))
    }

    func cancel(_ id: UUID) {
        if isAsking(for: id) { end(nil) }
    }

    private func end(_ answer: NameAnswer?) {
        guard let question else { return }
        self.question = nil
        let panel = self.panel
        self.panel = nil
        // Ordering the panel out gives the keyboard back to the app in front.
        panel?.orderOut(nil)
        if let answer { question.answer(answer) }
        onEnd?(question.id)
    }
}

/// A field with the suggested name in it, and Done.
@MainActor
final class NamePromptPanel: CapturePanel, NSTextFieldDelegate {
    let field = NSTextField()
    let doneButton = PillButton(name: String(localized: .namePromptUse), parts: [.text(String(localized: .commonDone))], accent: true)
    /// Return or Done.
    var onDone: (() -> Void)?
    /// Esc.
    var onKeep: (() -> Void)?

    init(name: String) {
        let inset = ChromeDrawing.noticeInset, gap = ChromeDrawing.capturePanelGap, spacing = ChromeDrawing.gap
        let title = NSTextField(labelWithString: String(localized: .namePromptTitle))
        title.font = Typography.toolbarSecondary
        title.textColor = .secondaryLabelColor
        field.font = Typography.toolbar
        field.stringValue = name
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setAccessibilityLabel(String(localized: .editorPresetName))
        doneButton.body.worksWhileInactive = true
        let content = NSView()
        let titleHeight = title.fittingSize.height, fieldHeight = field.fittingSize.height
        field.frame = CGRect(x: inset, y: inset, width: ChromeDrawing.namePromptFieldWidth, height: fieldHeight)
        title.frame = CGRect(x: inset, y: field.frame.maxY + spacing, width: ChromeDrawing.namePromptFieldWidth, height: titleHeight)
        doneButton.frame = CGRect(x: field.frame.maxX + gap, y: (field.frame.midY - ChromeDrawing.pillHeight / 2).rounded(),
                                  width: doneButton.naturalWidth, height: ChromeDrawing.pillHeight)
        [title, field, doneButton].forEach(content.addSubview)
        content.frame = CGRect(x: 0, y: 0, width: doneButton.frame.maxX + inset, height: title.frame.maxY + inset)
        super.init(content: content)
        self.title = String(localized: .namePromptTitle)
        // With the thumbnails: the next selection goes over it.
        level = .floating
        field.delegate = self
        doneButton.onPress = { [weak self] in self?.onDone?() }
    }

    override var canBecomeKey: Bool { true }

    func selectName() {
        makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)): onDone?()
        case #selector(NSResponder.cancelOperation(_:)): onKeep?()
        default: return false
        }
        return true
    }

    /// Esc while the field does not have the keyboard.
    override func cancelOperation(_ sender: Any?) { onKeep?() }
}
