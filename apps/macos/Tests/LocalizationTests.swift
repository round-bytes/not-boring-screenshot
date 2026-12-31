import XCTest
@testable import Openshot

/// Text the user reads comes from the string catalog (docs/localization.md).
final class LocalizationTests: XCTestCase {
    /// Literals that look like text and are not to be translated: brands,
    /// units, numbers, folder and file names, system values and internals.
    private static let notTranslated: [String: Set<String>] = [
        "AppEnvironment.swift": ["previous area"],  // a log's label
        "BackgroundStore.swift": ["not a preset name", "not a valid background", "Backgrounds"],
        "CaptureStore.swift": ["Captures", "Drag", "Clipboard"],
        "DriveService.swift": ["Google Drive", #"DriveConfig(clientId: \(), clientSecret: <redacted>, endpoints: \())"#],
        "EditorTopBar.swift": [#"\() × \() px"#, #"\() pt"#, "%.1f pt", "I, II, III, IV …", "I, II..", "Minimize", "None"],
        "HistoryStore.swift": ["History"],
        "Icon.swift": ["Aa"],  // letter shapes on the rounded text style icon
        "KeychainSecretStore.swift": [#"keychain status \()"#],
        "MenuSample.swift": ["Aa"],  // letter shapes that show a size
        "DriveFolder.swift": ["Openshot"],
        "MainMenu.swift": ["Openshot"],
        // File names do not change with the language.
        "NameTemplate.swift": [
            "Screenshot {year}-{month}-{day} at {hour}.{minute}.{second}",
            "{kind} {year}-{month}-{day} at {hour}.{minute}.{second}",
            "Screenshot", "Image", "Recording",
        ],
        "OnboardingWindowController.swift": [#"welcome guide shown at \()"#],
        // The system app whose icon the guide shows.
        "SystemKeysStep.swift": ["/System/Applications/System Settings.app"],  // a log
        "RecordingWatch.swift": ["Recording the screen"],  // shown by pmset only
        "ScrollingPanel.swift": [#"\() px"#],
        "SoundPlayer.swift": [
            "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif",
            "Tink",
        ],
        "StatusItemLook.swift": ["Openshot"],
        "TrimWindowController.swift": ["Trim"],  // the toolbar's identifier
        "AppSettings.swift": ["Desktop"],
        "WindowBackdrop.swift": ["Wallpaper"],
    ]

    func testNoSourceFileWritesItsOwnText() throws {
        var unused = Self.notTranslated
        var found: [String] = []
        for url in try sourceFiles() {
            let name = url.lastPathComponent
            for literal in SourceLiterals.text(in: try String(contentsOf: url, encoding: .utf8)) {
                if Self.notTranslated[name]?.contains(literal.text) == true {
                    unused[name]?.remove(literal.text)
                } else {
                    found.append("\(name):\(literal.line) \"\(literal.text)\"")
                }
            }
        }
        XCTAssertEqual(found, [], "put these in Localizable.xcstrings, or list them above if nobody translates them")
        XCTAssertEqual(unused.filter { !$0.value.isEmpty }, [:], "listed above and no longer in the source")
    }

    /// The scanner itself: what it takes for text, and what it passes over.
    func testTheScannerSeesTextAndNothingElse() {
        let source = #"""
        // "A comment is passed over"
        let a = "Save As…"
        let b = "Ended early. \(reason ?? "no reason given") Sorry."
        let c = "captureArea"; let d = "⌘S"; let e = "public.png"
        log.notice("a log is for us")
        let f = String(localized: .menuCaptureArea)
        """#
        XCTAssertEqual(SourceLiterals.text(in: source).map(\.text), ["Save As…", #"Ended early. \() Sorry."#, "no reason given"])
    }

    func testEveryCatalogKeyIsUsed() throws {
        // The compiled catalog in the app; counted sentences are in the second file.
        let keys = try ["strings", "stringsdict"].flatMap { type -> [String] in
            let url = try XCTUnwrap(Bundle(for: AppDelegate.self).url(forResource: "Localizable", withExtension: type))
            return try XCTUnwrap(NSDictionary(contentsOf: url)?.allKeys as? [String])
        }
        XCTAssertGreaterThan(keys.count, 500, "the catalog is in the app")
        let sources = try sourceFiles().map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        // Xcode's symbol for `menu.captureArea` is `.menuCaptureArea`.
        let unused = keys.filter { key in
            let parts = key.split(separator: ".")
            let symbol = parts.prefix(1).joined() + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            return sources.range(of: #"\.\#(symbol)\b"#, options: .regularExpression) == nil
        }
        XCTAssertEqual(unused.sorted(), [], "nothing shows these")
    }

    /// A sentence that shows a count has its singular.
    func testACountOfOneReadsAsOne() {
        XCTAssertEqual(String(localized: .settingsOptionSeconds(count: 1)), "1 Second")
        XCTAssertEqual(String(localized: .settingsOptionSeconds(count: 5)), "5 Seconds")
        XCTAssertEqual(String(localized: .errorTooManyPresets(count: 1)), "There is already 1 preset. Delete it first.")
        XCTAssertEqual(String(localized: .errorTooManyPresets(count: 50)), "There are already 50 presets. Delete one first.")
    }

    private func sourceFiles() throws -> [URL] {
        let sources = try XCTUnwrap(Bundle(for: Self.self).resourceURL).appendingPathComponent("Sources")
        let all = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        let files = all.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100, "the app's source is in the test bundle")
        return files.sorted { $0.path < $1.path }
    }
}

/// The string literals of a Swift file that look like text for a person: more
/// than one word, or one capitalised word. Interpolations are cut to `\()`.
private enum SourceLiterals {
    struct Literal { let line: Int; let text: String }

    private static let logs = #"\b(log|logger|Log\.\w+)\.(debug|info|notice|warning|error|fault)\(|\bfatalError\(|\bprecondition|\bassert|Logger\(|os_log"#

    static func text(in source: String) -> [Literal] {
        source.components(separatedBy: "\n").enumerated().flatMap { index, line -> [Literal] in
            guard line.range(of: logs, options: .regularExpression) == nil else { return [] }
            var rest = Substring(line)
            return literals(in: &rest).filter(looksLikeText).map { Literal(line: index + 1, text: $0) }
        }
    }

    /// Reads code to the end of the line, or to the parenthesis that closes an
    /// interpolation. A literal comes before the ones inside it.
    private static func literals(in code: inout Substring, insideInterpolation: Bool = false) -> [String] {
        var found: [String] = []
        var depth = 0
        while let next = code.popFirst() {
            switch next {
            case "/" where code.first == "/":
                code = ""
            case "(":
                depth += 1
            case ")":
                if depth == 0 && insideInterpolation { return found }
                depth -= 1
            case "\"":
                var text = ""
                var nested: [String] = []
                while let character = code.popFirst(), character != "\"" {
                    guard character == "\\", let escaped = code.popFirst() else {
                        text.append(character)
                        continue
                    }
                    if escaped == "(" {
                        nested += literals(in: &code, insideInterpolation: true)
                        text += #"\()"#
                    } else {
                        text += "\\\(escaped)"
                    }
                }
                found.append(text)
                found += nested
            default:
                break
            }
        }
        return found
    }

    private static func looksLikeText(_ literal: String) -> Bool {
        let words = literal.replacingOccurrences(of: #"\()"#, with: "")
        if words.contains(" ") && words.range(of: "[A-Za-z]{2}", options: .regularExpression) != nil { return true }
        return words == "OK" || words.range(of: "^[A-Z][a-z]+(-[A-Za-z]+)*[…:.?!]?$", options: .regularExpression) != nil
    }
}
