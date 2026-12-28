import XCTest
@testable import NotBoringScreenshot

/// The full colour picker and the colours the user keeps.
@MainActor
final class ColorPickerTests: XCTestCase {
    fileprivate final class Kept: FavoriteColorKeeping {
        var favoriteColors: [String] = []
    }

    private let teal = FfiColor(r: 23, g: 181, b: 196, a: 255)

    func testAColourSurvivesTheTripThroughHueSaturationAndBrightness() {
        for preset in EditorPalette.presets {
            XCTAssertEqual(ColorValue(preset.ffi).ffi, preset.ffi, preset.name)
        }
        XCTAssertEqual(ColorValue(FfiColor(r: 1, g: 2, b: 3, a: 128)).ffi, FfiColor(r: 1, g: 2, b: 3, a: 128))
    }

    func testHexCodesAreReadAndWritten() {
        XCTAssertEqual(ColorValue.color(hex: "#17b5c4"), teal)
        XCTAssertEqual(ColorValue.color(hex: " 17B5C480 "), FfiColor(r: 23, g: 181, b: 196, a: 128))
        XCTAssertEqual(ColorValue.color(hex: "F00"), FfiColor(r: 255, g: 0, b: 0, a: 255))
        for wrong in ["", "#12345", "nothex", "+12AB34"] {
            XCTAssertNil(ColorValue.color(hex: wrong), wrong)
        }
        XCTAssertEqual(ColorValue.hex(teal), "#17B5C4")
        XCTAssertEqual(ColorValue.hex(FfiColor(r: 23, g: 181, b: 196, a: 128)), "#17B5C480")
    }

    func testTenColoursAreKeptOnceEachAndTheOldestMakesWay() {
        let kept = Kept()
        for i in 0..<11 { kept.addFavorite(FfiColor(r: UInt8(i), g: 0, b: 0, a: 255)) }
        kept.addFavorite(FfiColor(r: 10, g: 0, b: 0, a: 255))
        XCTAssertEqual(kept.favorites.map(\.r), Array(1...10))
        kept.removeFavorite(FfiColor(r: 5, g: 0, b: 0, a: 255))
        XCTAssertEqual(kept.favorites.count, 9)
    }

    func testDraggingChoosesOnceWhenTheButtonIsReleased() {
        let picker = ColorPickerView(current: EditorPalette.presets[0].ffi, store: nil)
        var chosen: [FfiColor] = []
        picker.onChoose = { chosen.append($0) }
        picker.hueBar.move(to: CGPoint(x: picker.hueBar.bounds.width / 3, y: 0))
        picker.square.move(to: CGPoint(x: picker.square.bounds.width, y: 0))
        XCTAssertEqual(chosen, [], "not while dragging")
        picker.square.onRelease?()
        XCTAssertEqual(chosen, [FfiColor(r: 0, g: 255, b: 0, a: 255)])
        XCTAssertEqual(picker.hexField.stringValue, "#00FF00")
    }

    func testTypedValuesChooseAndNonsenseIsPutBack() {
        let picker = ColorPickerView(current: teal, store: nil)
        var chosen: [FfiColor] = []
        picker.onChoose = { chosen.append($0) }
        picker.commit(picker.hexField)
        XCTAssertEqual(chosen, [], "an untouched field chooses nothing")
        picker.hexField.stringValue = "zzz"
        picker.commit(picker.hexField)
        XCTAssertEqual(picker.hexField.stringValue, "#17B5C4")
        picker.channelFields[0].stringValue = "999"
        picker.commit(picker.channelFields[0])
        XCTAssertEqual(chosen.last, FfiColor(r: 255, g: 181, b: 196, a: 255))
        picker.channelFields[3].stringValue = "50"
        picker.commit(picker.channelFields[3])
        XCTAssertEqual(chosen.last?.a, 128)
    }

    func testTheEyedropperKeepsTheOpacity() {
        let picker = ColorPickerView(current: FfiColor(r: 0, g: 0, b: 0, a: 100), store: nil)
        var chosen: FfiColor?
        picker.onChoose = { chosen = $0 }
        picker.sample = { $0(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)) }
        picker.eyedropper.performClick(nil)
        XCTAssertEqual(chosen, FfiColor(r: 255, g: 0, b: 0, a: 100))
    }

    func testKeptColoursShowInTheirColumnAndCanBeRemoved() throws {
        let kept = Kept()
        let picker = ColorPickerView(current: teal, store: kept)
        XCTAssertEqual(picker.favoriteDots.count, 0)
        picker.addButton.performClick(nil)
        XCTAssertEqual(kept.favoriteColors, ["#17B5C4"])
        XCTAssertEqual(picker.favoriteDots.map(\.preset.ffi), [teal])
        XCTAssertTrue(picker.favoriteDots[0].isCurrent)
        let item = try XCTUnwrap(picker.favoriteDots[0].menu?.items.first)
        _ = item.target?.perform(item.action, with: item)
        XCTAssertEqual(kept.favoriteColors, [])
        XCTAssertEqual(picker.favoriteDots.count, 0)
    }

    func testTheSettingsKeepTheColours() {
        let suite = "colors-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        AppSettings(defaults: defaults).addFavorite(teal)
        XCTAssertEqual(AppSettings(defaults: defaults).favorites, [teal])
    }
}

extension ColorPickerTests {
    /// The picker as a picture, when a folder is asked for.
    func testRenderThePicker() throws {
        guard let folder = ProcessInfo.processInfo.environment["NBS_SNAPSHOT_DIR"] else { return }
        let kept = Kept()
        kept.favoriteColors = ["#336699", "#17B5C480"]
        let picker = ColorPickerView(current: EditorPalette.presets[5].ffi, store: kept)
        let palette = ColorPaletteView(current: EditorPalette.presets[5].ffi, showsNames: false)
        palette.frame.size = palette.fittingSize
        for (name, view) in [("picker", picker as NSView), ("strip", palette as NSView)] {
            view.appearance = NSAppearance(named: .darkAqua)
            let back = NSView(frame: view.frame)
            back.wantsLayer = true
            back.layer?.backgroundColor = NSColor(white: 0.16, alpha: 1).cgColor
            back.appearance = view.appearance
            back.addSubview(view)
            back.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(back.bitmapImageRepForCachingDisplay(in: back.bounds))
            back.cacheDisplay(in: back.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }
}
