import CoreGraphics
import Foundation
import Vision

struct RecognitionOptions: Equatable {
    /// A language identifier; nil detects the language.
    var language: String?
    var keepLineBreaks: Bool
}

/// Reads the text in a picture.
protocol TextRecognizing: Sendable {
    func recognize(_ image: CGImage, _ options: RecognitionOptions) async throws -> String
}

/// The system's recogniser. It runs on this Mac; nothing is sent anywhere.
/// A QR code in the picture is read in place of the text around it.
final class VisionTextRecognizer: TextRecognizing {
    /// The languages this version of macOS reads.
    static let languages: [String] = (try? request().supportedRecognitionLanguages()) ?? []

    /// `language` when this version of macOS reads it, else nil (automatic).
    static func usable(_ language: String?) -> String? {
        language.flatMap { languages.contains($0) ? $0 : nil }
    }

    private static func request() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        return request
    }

    func recognize(_ image: CGImage, _ options: RecognitionOptions) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = Self.request()
            if let language = Self.usable(options.language) {
                request.recognitionLanguages = [language]
                request.automaticallyDetectsLanguage = false
            } else {
                request.automaticallyDetectsLanguage = true
            }
            let codes = VNDetectBarcodesRequest()
            codes.symbologies = [.qr]
            try VNImageRequestHandler(cgImage: image).perform([request, codes])
            let payloads = (codes.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap(\.payloadStringValue)
            if !payloads.isEmpty { return payloads.joined(separator: "\n") }
            let lines = (request.results ?? []).compactMap { line in
                line.topCandidates(1).first.map { (text: $0.string, box: line.boundingBox) }
            }
            return TextAssembly.assemble(lines: lines, keepLineBreaks: options.keepLineBreaks)
        }.value
    }
}

/// Puts recognised lines together in reading order.
enum TextAssembly {
    private struct Row {
        var pieces: [(text: String, box: CGRect)]
        var box: CGRect

        var text: String { pieces.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ") }

        /// Beside this row's first piece: they share half their height.
        func holds(_ other: CGRect) -> Bool {
            let first = pieces[0].box
            return min(first.maxY, other.maxY) - max(first.minY, other.minY) > min(first.height, other.height) / 2
        }
    }

    /// Top to bottom, then left to right. `box` is in any unit, y up.
    ///
    /// With line breaks, a blank line stands for a gap taller than a line.
    /// Without, lines are joined by spaces and a word divided at a line's
    /// end is put back together.
    static func assemble(lines: [(text: String, box: CGRect)], keepLineBreaks: Bool) -> String {
        var rows: [Row] = []
        for line in lines.sorted(by: { $0.box.midY > $1.box.midY }) {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let last = rows.indices.last, rows[last].holds(line.box) {
                rows[last].pieces.append((text, line.box))
                rows[last].box = rows[last].box.union(line.box)
            } else {
                rows.append(Row(pieces: [(text, line.box)], box: line.box))
            }
        }
        guard var result = rows.first?.text else { return "" }
        for (above, row) in zip(rows, rows.dropFirst()) {
            if keepLineBreaks {
                let gap = above.box.minY - row.box.maxY
                result += gap > (above.box.height + row.box.height) / 2 ? "\n\n" : "\n"
            } else if isDivided(result, before: row.text) {
                result.removeLast()
            } else {
                result += " "
            }
            result += row.text
        }
        return result
    }

    /// A letter then a hyphen at the end, and a small letter next.
    private static func isDivided(_ text: String, before next: String) -> Bool {
        guard let hyphen = text.last, "-\u{2010}\u{00AD}".contains(hyphen), text.dropLast().last?.isLetter == true else { return false }
        return next.first?.isLowercase == true
    }
}
