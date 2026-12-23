import AppKit
import os

/// What happened to the text of an area.
enum TextNotice: Equatable {
    /// On the clipboard. `link` when the text is one web address.
    case copied(String, link: URL?)
    case nothingFound
}

/// Tells the user about it, for a moment.
@MainActor
protocol TextNoticePresenting: AnyObject {
    func show(_ notice: TextNotice)
}

/// Reads the text in a captured picture and puts it on the clipboard. The
/// picture stays in memory: no file, no thumbnail.
@MainActor
final class TextCapture {
    private let settings: AppSettings
    private let recognizer: TextRecognizing
    private let pasteboard: NSPasteboard
    private let notice: TextNoticePresenting
    private let log = Logger(subsystem: "com.roundbytes.notboringscreenshot", category: "text")
    /// Counts the pictures given, so only the newest reaches the clipboard.
    private var newest = 0

    init(settings: AppSettings, recognizer: TextRecognizing = VisionTextRecognizer(), pasteboard: NSPasteboard,
         notice: TextNoticePresenting) {
        self.settings = settings
        self.recognizer = recognizer
        self.pasteboard = pasteboard
        self.notice = notice
    }

    /// `lineBreaks` nil follows the setting. Returns at once.
    @discardableResult
    func begin(_ image: CGImage, lineBreaks: Bool?) -> Task<Void, Never> {
        newest += 1
        let number = newest
        let options = RecognitionOptions(language: settings.ocrLanguage, keepLineBreaks: lineBreaks ?? settings.ocrKeepLineBreaks)
        return Task {
            var text = ""
            do {
                text = try await recognizer.recognize(image, options)
            } catch {
                log.error("text recognition failed: \(error.localizedDescription, privacy: .public)")
            }
            guard number == newest else { return }
            finish(text)
        }
    }

    private func finish(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return notice.show(.nothingFound) }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        notice.show(.copied(text, link: settings.ocrDetectLinks ? Self.link(in: text) : nil))
    }

    /// The web address `text` is, when it is one and nothing else.
    static func link(in text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let whole = NSRange(text.startIndex..., in: text)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
              let match = detector.firstMatch(in: text, range: whole), match.range == whole,
              let url = match.url, ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}
