import AppKit

/// "Starting number:" with a field and a stepper, a row of the counter
/// menu. Every whole number from 1 to 9999 takes effect as it is typed.
@MainActor
final class StartingNumberRow: NSView, NSTextFieldDelegate {
    static let range = 1...9999

    let field = NSTextField(string: "")
    let stepper = NSStepper()
    var onChange: ((UInt32) -> Void)?
    /// Return: the menu can close.
    var onReturn: (() -> Void)?

    init(number: UInt32) {
        super.init(frame: .zero)
        let label = NSTextField(labelWithString: String(localized: .editorStartingNumber))
        label.font = .menuFont(ofSize: 0)
        field.font = .menuFont(ofSize: 0)
        field.alignment = .right
        field.integerValue = Int(number)
        field.delegate = self
        field.setAccessibilityLabel(String(localized: .editorStartingNumber))
        stepper.minValue = Double(Self.range.lowerBound)
        stepper.maxValue = Double(Self.range.upperBound)
        stepper.valueWraps = false
        stepper.integerValue = Int(number)
        stepper.target = self
        stepper.action = #selector(stepped)
        let row = NSStackView(views: [label, field, stepper])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 3, left: 29, bottom: 3, right: 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 46).isActive = true
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        frame.size = fittingSize
        autoresizingMask = .width
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The keyboard goes to the field once the menu shows the row.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        window.makeFirstResponder(field)
        field.selectText(nil)
    }

    /// The number in `text`; nil when it is not a whole number in range.
    static func number(in text: String) -> UInt32? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), range.contains(value) else { return nil }
        return UInt32(value)
    }

    @objc private func stepped() {
        field.integerValue = stepper.integerValue
        onChange?(UInt32(stepper.integerValue))
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let number = Self.number(in: field.stringValue) else { return }
        stepper.integerValue = Int(number)
        onChange?(number)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.insertNewline(_:)) else { return false }
        onReturn?()
        return true
    }
}
