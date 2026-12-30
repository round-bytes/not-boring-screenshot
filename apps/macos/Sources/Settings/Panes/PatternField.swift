import AppKit
import SwiftUI

/// Puts tokens into the pattern where the caret is.
@MainActor
final class TokenInsertion: ObservableObject {
    weak var field: PatternTextView?

    func insert(_ token: String) {
        guard let field else { return }
        if field.window?.firstResponder !== field { field.window?.makeFirstResponder(field) }
        field.insertText(token, replacementRange: field.selectedRange())
    }
}

/// An element of a name as a chip in the text.
final class TokenAttachment: NSTextAttachment {
    let token: NameTemplate.Token

    init(_ token: NameTemplate.Token) {
        self.token = token
        super.init(data: nil, ofType: nil)
        let picture = Self.picture(of: token)
        image = picture
        bounds = CGRect(origin: CGPoint(x: 0, y: -3), size: picture.size)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    static func picture(of token: NameTemplate.Token) -> NSImage {
        let text = NSAttributedString(string: token.symbol, attributes: [.font: Typography.nameToken, .foregroundColor: NSColor.labelColor])
        let words = text.size(), size = CGSize(width: max(words.width.rounded(.up) + 28, 51), height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.controlAccentColor.withAlphaComponent(0.4).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
            text.draw(at: CGPoint(x: (rect.width - words.width) / 2, y: (rect.height - words.height) / 2))
            return true
        }
        image.accessibilityDescription = token.title
        return image
    }
}

/// A pattern being edited. A token in what is typed, pasted or dropped turns
/// into its chip; what leaves it, by copying or as `pattern`, is text again.
final class PatternTextView: NSTextView {
    static let usual: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize), .foregroundColor: NSColor.labelColor]

    var pattern: String {
        get { Self.pattern(of: attributedString()) }
        set {
            textStorage?.setAttributedString(Self.text(of: newValue))
            typingAttributes = Self.usual
        }
    }

    static func text(of pattern: String) -> NSAttributedString {
        NameTemplate.parts(of: pattern).reduce(into: NSMutableAttributedString()) { text, part in
            switch part {
            case .text(let words): text.append(NSAttributedString(string: words, attributes: usual))
            case .token(let token):
                let chip = NSMutableAttributedString(attachment: TokenAttachment(token))
                chip.addAttributes(usual, range: NSRange(location: 0, length: chip.length))
                text.append(chip)
            }
        }
    }

    static func pattern(of text: NSAttributedString) -> String {
        var pattern = ""
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            // Two chips of one kind side by side are still two.
            pattern += (value as? TokenAttachment).map { String(repeating: $0.token.text, count: range.length) }
                ?? (text.string as NSString).substring(with: range)
        }
        return pattern
    }

    override func didChangeText() {
        makeChips()
        super.didChangeText()
    }

    /// Tokens written out become chips, and the caret stays behind them.
    private func makeChips() {
        guard let storage = textStorage else { return }
        for token in NameTemplate.Token.allCases {
            while case let range = (storage.string as NSString).range(of: token.text), range.location != NSNotFound {
                let caret = selectedRange().location
                storage.replaceCharacters(in: range, with: Self.text(of: token.text))
                if caret >= NSMaxRange(range) { setSelectedRange(NSRange(location: caret - range.length + 1, length: 0)) }
            }
        }
        typingAttributes = Self.usual
    }

    /// A name has one line, whatever is pasted.
    override func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString).map(Self.pattern) ?? string as? String ?? ""
        super.insertText(text.components(separatedBy: .newlines).joined(separator: " "), replacementRange: replacementRange)
    }

    override func insertNewline(_ sender: Any?) { window?.defaultButtonCell?.performClick(nil) }
    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(nil) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(nil) }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return super.writeSelection(to: pasteboard, type: type) }
        return pasteboard.setString(Self.pattern(of: attributedString().attributedSubstring(from: selectedRange())), forType: .string)
    }
}

struct PatternField: NSViewRepresentable {
    @Binding var text: String
    let insertion: TokenInsertion

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = PatternTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 44))
        view.isRichText = false
        view.allowsUndo = true
        view.autoresizingMask = [.width]
        view.textContainerInset = NSSize(width: 0, height: 5)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.delegate = context.coordinator
        view.setAccessibilityLabel(String(localized: .settingsNamePattern))
        view.pattern = text
        insertion.field = view
        let scroll = NSScrollView()
        scroll.documentView = view
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scroll.documentView as? PatternTextView, view.pattern != text else { return }
        view.pattern = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? PatternTextView { text.wrappedValue = view.pattern }
        }
    }
}
