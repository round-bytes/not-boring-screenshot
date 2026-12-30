import Foundation

/// The pattern the names of captures are made from: text with tokens such as
/// `{year}` in it. The "@2x" suffix, the extension and a number for a name
/// already taken come after it (`FileNaming`).
struct NameTemplate: Equatable {
    var pattern: String

    static let standard = NameTemplate(pattern: "Screenshot {year}-{month}-{day} at {hour}.{minute}.{second}")
    /// What the standard pattern becomes for a recording.
    private static let standardForRecordings = "{kind} {year}-{month}-{day} at {hour}.{minute}.{second}"

    /// A part of a pattern that is filled in for each capture.
    enum Token: String, CaseIterable {
        case year, month, monthName, day, weekday, window, app, hour, minute, second, ampm, random, counter, kind

        /// As it stands in a pattern.
        var text: String { "{\(rawValue)}" }

        /// What the file name sheet writes on its chip.
        var symbol: String {
            switch self {
            case .year: "%y"
            case .month: "%m"
            case .monthName: "%n"
            case .day: "%d"
            case .weekday: "%w"
            case .window: "%t"
            case .app: "%a"
            case .hour: "%H"
            case .minute: "%M"
            case .second: "%S"
            case .ampm: "%p"
            case .random: "%r"
            case .counter: "%i"
            case .kind: "%k"
            }
        }

        var title: String {
            switch self {
            case .year: String(localized: .namePromptTokenYear)
            case .month: String(localized: .namePromptTokenMonth)
            case .monthName: String(localized: .namePromptTokenMonthName)
            case .day: String(localized: .namePromptTokenDay)
            case .weekday: String(localized: .namePromptTokenWeekday)
            case .window: String(localized: .namePromptTokenWindow)
            case .app: String(localized: .namePromptTokenApp)
            case .hour: String(localized: .namePromptTokenHour)
            case .minute: String(localized: .namePromptTokenMinute)
            case .second: String(localized: .namePromptTokenSecond)
            case .ampm: String(localized: .namePromptTokenAmPm)
            case .random: String(localized: .namePromptTokenRandom)
            case .counter: String(localized: .namePromptTokenCounter)
            case .kind: String(localized: .namePromptTokenKind)
            }
        }
    }

    /// Never empty, and always allowed as a file name. A token this version
    /// does not know stays as typed. With `{ampm}` in the pattern the hour
    /// goes to 12.
    func name(date: Date, kind: CaptureKind, counter: Int, timeZone: TimeZone = .current, source: CaptureSource? = nil,
              removesIllegal: Bool = false, random: () -> String = Self.randomCharacters) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute, .second], from: date)
        func digits(_ value: Int?, _ count: Int = 2) -> String {
            let text = String(value ?? 0)
            return String(repeating: "0", count: max(count - text.count, 0)) + text
        }
        /// `value`, from 1, as one of `names`.
        func named(_ names: [String], _ value: Int?) -> String {
            let index = (value ?? 1) - 1
            return names.indices.contains(index) ? names[index] : ""
        }
        let pattern = kind == .recording && self == .standard ? Self.standardForRecordings : pattern
        let hour = parts.hour ?? 0
        let isOf12 = pattern.contains(Token.ampm.text)
        calendar.locale = .current
        func value(_ token: Token) -> String {
            switch token {
            case .year: digits(parts.year, 4)
            case .month: digits(parts.month)
            case .monthName: named(calendar.standaloneMonthSymbols, parts.month)
            case .day: digits(parts.day)
            case .weekday: named(calendar.standaloneWeekdaySymbols, parts.weekday)
            case .window: source?.windowTitle ?? ""
            case .app: source?.appName ?? ""
            case .hour: digits(isOf12 ? (hour + 11) % 12 + 1 : hour)
            case .minute: digits(parts.minute)
            case .second: digits(parts.second)
            case .ampm: hour < 12 ? calendar.amSymbol : calendar.pmSymbol
            case .random: random()
            case .counter: String(counter)
            case .kind: Self.word(for: kind)
            }
        }
        // Part by part, so that a window's title with a token in it stays.
        let filled = Self.parts(of: pattern).map { part in
            switch part {
            case .text(let text): text
            case .token(let token): value(token)
            }
        }.joined()
        return Self.fileName(from: removesIllegal ? Self.withoutIllegal(filled) : filled)
            ?? Self.standard.name(date: date, kind: kind, counter: counter, timeZone: timeZone)
    }

    /// A pattern taken apart: the text, and the tokens in it.
    enum Part: Equatable {
        case text(String)
        case token(Token)
    }

    static func parts(of pattern: String) -> [Part] {
        var parts: [Part] = [], text = "", rest = Substring(pattern)
        while let first = rest.first {
            if first == "{", let token = Token.allCases.first(where: { rest.hasPrefix($0.text) }) {
                if !text.isEmpty { parts.append(.text(text)) }
                text = ""
                parts.append(.token(token))
                rest = rest.dropFirst(token.text.count)
            } else {
                text.append(first)
                rest = rest.dropFirst()
            }
        }
        return text.isEmpty ? parts : parts + [.text(text)]
    }

    /// Four letters and digits, none easily taken for another.
    static func randomCharacters() -> String {
        String((0..<4).compactMap { _ in "abcdefghjkmnpqrstuvwxyz23456789".randomElement() })
    }

    /// `text` without what another system refuses in a file name.
    static func withoutIllegal(_ text: String) -> String {
        let refused = #"/\:*?"<>|"#
        return text.filter { !refused.contains($0) }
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
