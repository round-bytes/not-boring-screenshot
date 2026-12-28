import XCTest
@testable import NotBoringScreenshot

@MainActor
final class IconTests: XCTestCase {
    private static let symbols = EditorTools.otherSymbols
        + ["xmark", "pin", "pencil", "viewfinder", "display", "macwindow", "gearshape", "arrow.clockwise"]

    /// How many pixels of `image` have any ink, drawn at 2x.
    private static func inkedPixels(_ image: NSImage) -> Int {
        let size = image.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return 0 }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        var count = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 {
                count += 1
            }
        }
        return count
    }

    func testEveryRoleHasAnImageInEveryPlace() throws {
        for role in Icon.Role.allCases {
            for place in [Icon.Place.toolbar, .card, .menu, .tab] {
                let image = try XCTUnwrap(Icon.image(role, role.rawValue, for: place), "\(role) for \(place)")
                XCTAssertTrue(image.isTemplate, "\(role): glyphs take the control's colour")
                // The narrowest glyph (a chevron) is 8 points wide at the card's 11-point size.
                XCTAssertGreaterThanOrEqual(image.size.width, 8, "\(role) for \(place)")
                XCTAssertGreaterThanOrEqual(image.size.height, 8, "\(role) for \(place)")
                XCTAssertGreaterThan(Self.inkedPixels(image), 20, "\(role) for \(place) draws something")
                XCTAssertEqual(image.accessibilityDescription, role.rawValue)
            }
        }
    }

    func testDrawnGlyphsMatchTheSymbolsInSize() throws {
        // A drawn glyph and an SF Symbol side by side in the strip: no more
        // than a few points apart.
        let symbol = try XCTUnwrap(Icon.image(.rectangle, "Rectangle"))
        for role in [Icon.Role.text, .redaction, .spotlight, .highlighter, .background, .flip, .arrowTapered, .formEllipse,
                     .camera, .recordVideo, .cameraOff, .upload] {
            let drawn = try XCTUnwrap(Icon.image(role, role.rawValue))
            XCTAssertEqual(drawn.size.height, symbol.size.height, accuracy: 4, "\(role)")
        }
    }

    func testAStrokeSampleGrowsWithItsWidth() {
        let thin = Self.inkedPixels(Icon.strokeSample(width: 2, "2 pt"))
        let thick = Self.inkedPixels(Icon.strokeSample(width: 12, "12 pt"))
        XCTAssertGreaterThan(thick, thin * 2)
    }

    func testStripIsTheReferenceOrder() {
        XCTAssertEqual(EditorTools.strip.map(\.name), ["Move", "Rectangle", "Filled Rectangle", "Ellipse", "Line", "Arrow", "Text",
                                                       "Redaction", "Spotlight", "Counter", "Draw", "Highlighter"])
        XCTAssertEqual(EditorTools.strip.map(\.tool), [.select, .rectangle, .filledRectangle, .ellipse, .line, .arrow, .text,
                                                       .redaction, .spotlight, .counter, .pencil, .highlighter])
        XCTAssertEqual(EditorTools.strip.map(\.role), [.move, .rectangle, .filledRectangle, .ellipse, .line, .arrow, .text,
                                                       .redaction, .spotlight, .counter, .draw, .highlighter])
        for info in EditorTools.strip {
            XCTAssertEqual(info.command.tool, info.tool, "the key of \(info.name) picks \(info.name)")
        }
    }

    func testSpotlightHasACommandAndAKey() {
        XCTAssertEqual(EditorCommand.toolSpotlight.tool, .spotlight)
        XCTAssertEqual(EditorCommand.toolSpotlight.defaultShortcut, LocalShortcut(key: "h"))
        XCTAssertEqual(EditorCommand.toolSpotlight.title, "Spotlight Tool")
        // H picks it in the editor, and Settings › Shortcuts lists it with Crop.
        let suite = "IconTests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = LocalShortcutStore(defaults: UserDefaults(suiteName: suite)!, isCloudAvailable: false)
        XCTAssertEqual(EditorShortcutRouter.command(for: keyEvent("h"), in: store, isTyping: false), .toolSpotlight)
        XCTAssertNil(EditorShortcutRouter.command(for: keyEvent("h"), in: store, isTyping: true), "typing keeps the letter")
        let rows = ShortcutCatalogue.groups(isCloudAvailable: false).flatMap(\.rows).map(\.title)
        XCTAssertTrue(rows.contains("Spotlight Tool"))
        XCTAssertTrue(rows.contains("Crop Tool"))
    }

    /// Every role at toolbar size, on light and on dark, for a look by eye.
    func testRenderTheRoleSheet() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("set NBS_SNAPSHOT_DIR to write the role sheet")
        }
        let roles = Icon.Role.allCases
        let cell: CGFloat = 34
        let size = NSSize(width: cell * CGFloat(roles.count) + 16, height: cell * 2 + 16)
        let sheet = NSImage(size: size, flipped: true) { rect in
            for (row, (background, ink)) in [(NSColor.white, NSColor.black), (NSColor(white: 0.16, alpha: 1), NSColor.white)].enumerated() {
                background.setFill()
                CGRect(x: 0, y: 8 + cell * CGFloat(row) - (row == 0 ? 8 : 0), width: rect.width, height: cell + 8).fill()
                for (index, role) in roles.enumerated() {
                    guard let image = Icon.image(role, role.rawValue) else { continue }
                    let tinted = NSImage(size: image.size, flipped: false) { r in
                        image.draw(in: r)
                        ink.set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    let origin = CGPoint(x: 8 + cell * CGFloat(index) + (cell - image.size.width) / 2,
                                         y: 8 + cell * CGFloat(row) + (cell - image.size.height) / 2)
                    tinted.draw(in: CGRect(origin: origin, size: image.size))
                }
            }
            return true
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        sheet.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("roles.png"))
    }

    /// The symbols the system keeps for its own services and apps, from its
    /// own list.
    private static func reservedSymbols() throws -> Set<String> {
        let path = "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/symbol_restrictions.strings"
        let list = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: Any], "the system's list of reserved symbols")
        XCTAssertGreaterThan(list.count, 100, "the whole list is read")
        return Set(list.keys)
    }

    /// No glyph the app can show is one the system reserves: not from a
    /// role, a settings tab or the editor's lists, and no symbol name
    /// written anywhere in the sources.
    func testNoGlyphIsOneTheSystemReserves() throws {
        let reserved = try Self.reservedSymbols()
        var named: [(String, String)] = Icon.Role.allCases.flatMap { role in
            [role.symbol, role.struckSymbol].compactMap { $0 }.map { ("Icon.Role.\(role)", $0) }
        }
        // The settings tabs ask for roles, which the line above covers.
        XCTAssertEqual(Set(SettingsTab.allCases.map(\.glyph)).subtracting(Icon.Role.allCases), [])
        named += EditorTools.otherSymbols.map { ("EditorTools.otherSymbols", $0) }
        named += EditorTools.redactionStyles.map { ("EditorTools.redactionStyles", $0.symbol) }
        for (source, symbol) in named where reserved.contains(symbol) {
            XCTFail("\(source): \"\(symbol)\" is reserved by the system")
        }

        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = (FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100, "the sources are read")
        let quoted = try NSRegularExpression(pattern: "\"([a-z0-9.]+)\"")
        for file in files {
            for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                for match in quoted.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    let word = (line as NSString).substring(with: match.range(at: 1))
                    if reserved.contains(word) { XCTFail("\(file.lastPathComponent):\(index + 1): \"\(word)\" is reserved by the system") }
                }
            }
        }
    }

    func testEverySymbolResolvesInEveryPlace() {
        for symbol in Self.symbols {
            for place in [Icon.Place.toolbar, .card, .menu, .tab] {
                let image = Icon.image(symbol, symbol, for: place)
                XCTAssertNotNil(image, "\(symbol) for \(place)")
                XCTAssertEqual(image?.isTemplate, true, "glyphs take the control's colour")
            }
        }
    }

    func testToolbarGlyphsAreBoldAndMenusOneStepLighter() {
        XCTAssertEqual(Icon.Place.toolbar.weight, .bold)
        XCTAssertEqual(Icon.Place.card.weight, .bold)
        XCTAssertEqual(Icon.Place.menu.weight, .semibold)
    }

    func testToolbarTextIsOnePointAboveTheSystemSize() {
        XCTAssertEqual(Typography.toolbarSize, NSFont.systemFontSize + 1)
        XCTAssertEqual(Typography.toolbar.pointSize, 14)
        XCTAssertEqual(Typography.toolbarSecondary.pointSize, 12)
        XCTAssertEqual(Icon.Place.toolbar.pointSize, Typography.toolbarSize - 1, "glyphs sit one point under the text beside them")
    }

    /// Writes the glyphs before and after, for a look by eye.
    func testRenderTheGlyphSheet() throws {
        guard let dir = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else {
            throw XCTSkip("set NBS_SNAPSHOT_DIR to write the glyph sheet")
        }
        let symbols = Self.symbols
        let cell: CGFloat = 34
        let size = NSSize(width: cell * CGFloat(symbols.count) + 16, height: cell * 2 + 16)
        let sheet = NSImage(size: size, flipped: true) { rect in
            NSColor.white.setFill()
            rect.fill()
            for (index, symbol) in symbols.enumerated() {
                let before = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
                let after = Icon.image(symbol, symbol, for: .toolbar)
                for (row, image) in [before, after].enumerated() {
                    guard let image else { continue }
                    let tinted = NSImage(size: image.size, flipped: false) { r in
                        image.draw(in: r)
                        NSColor.black.set()
                        r.fill(using: .sourceAtop)
                        return true
                    }
                    let origin = CGPoint(x: 8 + cell * CGFloat(index) + (cell - image.size.width) / 2,
                                         y: 8 + cell * CGFloat(row) + (cell - image.size.height) / 2)
                    tinted.draw(in: CGRect(origin: origin, size: image.size))
                }
            }
            return true
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        sheet.draw(in: CGRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("glyphs.png"))
    }
}
