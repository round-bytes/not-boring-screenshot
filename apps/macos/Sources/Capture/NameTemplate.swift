import Foundation

/// The pattern the names of captures are made from: text with tokens such as
/// `{year}` in it. The "@2x" suffix, the extension and a number for a name
/// already taken come after it (`FileNaming`).
struct NameTemplate: Equatable {
    var pattern: String

    static let standard = NameTemplate(pattern: "Screenshot {year}-{month}-{day} at {hour}.{minute}.{second}")
    /// What the standard pattern becomes for a recording.
    private static let standardForRecordings = "{kind} {year}-{month}-{day} at {hour}.{minute}.{second}"

    static let tokens: [(token: String, meaning: String)] = [
        ("{year}", String(localized: .namePromptTokenYear)), ("{month}", String(localized: .namePromptTokenMonth)), ("{day}", String(localized: .namePromptTokenDay)), ("{hour}", String(localized: .namePromptTokenHour)), ("{minute}", String(localized: .namePromptTokenMinute)), ("{second}", String(localized: .namePromptTokenSecond)),
        ("{kind}", String(localized: .namePromptTokenKind)), ("{counter}", String(localized: .namePromptTokenCounter)),
    ]

    /// Never empty, and always allowed as a file name. A token this version
    /// does not know stays as typed.
    func name(date: Date, kind: CaptureKind, counter: Int, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func digits(_ value: Int?, _ count: Int = 2) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(count - text.count, 0)) + text
        }
        let values = [
            "{year}": digits(parts.year, 4), "{month}": digits(parts.month), "{day}": digits(parts.day),
            "{hour}": digits(parts.hour), "{minute}": digits(parts.minute), "{second}": digits(parts.second),
            "{kind}": Self.word(for: kind), "{counter}": String(counter),
        ]
        let pattern = kind == .recording && self == .standard ? Self.standardForRecordings : pattern
        let filled = values.reduce(pattern) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        return Self.fileName(from: filled) ?? Self.standard.name(date: date, kind: kind, counter: counter, timeZone: timeZone)
    }

    private static func word(for kind: CaptureKind) -> String {
        switch kind {
        case .area, .window, .fullscreen: return "Screenshot"
        case .imported: return "Image"
        case .recording: return "Recording"
        }
    }

    /// `text` as a file name without an extension: what a name cannot hold,
    /// and a dot at the start (which would hide the file), becomes "-". nil
    /// when nothing is left of it.
    static func fileName(from text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var name = ""
        for character in text {
            let refused = character == "/" || character == ":" || character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }
            let next = refused || (character == "." && name.allSatisfy { $0 == "-" }) ? "-" : character
            // Room for "@2x", a number and the extension in the 255 bytes a
            // name may have.
            guard name.utf8.count + String(next).utf8.count <= 200 else { break }
            name.append(next)
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// A name someone typed, which may end in an extension of ours.
    static func fileName(typed text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ending = (text as NSString).pathExtension
        let known = ExportFormat(fileExtension: ending) != nil || MediaType(fileExtension: ending) != nil
        return fileName(from: known ? (text as NSString).deletingPathExtension : text)
    }
}
