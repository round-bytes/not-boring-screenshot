import AppKit

enum SaveAnswer { case save, discard, cancel }

/// Closing the editor with changes that no picture holds yet.
@MainActor
enum SaveQuestion {
    static func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = String(localized: .editorSaveQuestion)
        alert.informativeText = String(localized: .editorSaveQuestionDetail)
        alert.addButton(withTitle: String(localized: .commonSaveShort))
        let discard = alert.addButton(withTitle: String(localized: .editorDontSave))
        // As in every Mac app.
        discard.keyEquivalent = "d"
        discard.keyEquivalentModifierMask = [.command]
        alert.addButton(withTitle: String(localized: .commonCancel))
        return alert
    }

    static func ask(on window: NSWindow, answer: @escaping (SaveAnswer) -> Void) {
        ScreenPresence.beginSheet(alert(), for: window) { response in
            switch response {
            case .alertFirstButtonReturn: answer(.save)
            case .alertSecondButtonReturn: answer(.discard)
            default: answer(.cancel)
            }
        }
    }

    /// Whether two documents show the same. The number the next annotation
    /// gets is left out: it stays higher after an undo.
    nonisolated static func isSame(_ one: String, _ other: String) -> Bool {
        one == other || shown(one) == shown(other)
    }

    private nonisolated static func shown(_ json: String) -> NSDictionary? {
        var document = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any]
        document?["next_id"] = nil
        return document.map { $0 as NSDictionary }
    }
}
