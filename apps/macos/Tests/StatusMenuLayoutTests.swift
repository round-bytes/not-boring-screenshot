import AppKit
import XCTest
@testable import NotBoringScreenshot

@MainActor
final class StatusMenuLayoutTests: XCTestCase {
    private func flatten(_ entries: [StatusMenuEntry]) -> [StatusMenuEntry] {
        entries.flatMap { entry -> [StatusMenuEntry] in
            if case let .submenu(_, _, children) = entry { return [entry] + flatten(children) }
            return [entry]
        }
    }

    func testEverySymbolResolves() {
        for entry in flatten(StatusMenuLayout.entries) {
            guard let symbol = entry.symbol else { continue }
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "missing SF Symbol \(symbol)")
        }
    }

    /// As in the reference: each feature has a glyph, the app's own lines none.
    func testTheFeaturesHaveASymbolAndTheAppItemsNone() {
        let plain = ["About Not Boring Screenshot…", "Welcome Guide…", "Settings…", "Quit"]
        for entry in flatten(StatusMenuLayout.entries) {
            guard let title = entry.title else { continue }
            var role: Icon.Role?
            if case .item(let item) = entry { role = item.role }
            XCTAssertEqual(entry.symbol == nil && role == nil, plain.contains(title), title)
        }
    }

    func testOrder() {
        let titles = StatusMenuLayout.entries.map { $0.title ?? "---" }
        XCTAssertEqual(titles, [
            "All-In-One", "Capture Area", "Capture Previous Area", "Capture Fullscreen", "Capture Window", "Scrolling Capture", "Self-Timer",
            "Capture Text (OCR)", "Record Screen", "---",
            "Hide Desktop Icons", "---",
            "Open…", "Open from Clipboard", "Pin to the Screen…", "---",
            "Capture History…", "Recently Uploaded", "---",
            "Overlays", "---",
            "About Not Boring Screenshot…", "Welcome Guide…", "---",
            "Settings…", "---",
            "Quit",
        ])
        guard case let .submenu(_, _, overlays) = StatusMenuLayout.entries[19] else { return XCTFail("Overlays is a submenu") }
        XCTAssertEqual(overlays.compactMap(\.title), [
            "Restore Recently Closed", "Close All Overlays", "Hide/Show Pinned", "Unlock All Pinned", "Close All Pinned",
        ])
    }

    /// macOS 27 leaves menu images out unless an item asks for its own.
    func testTheImagesAreAskedToShow() throws {
        guard #available(macOS 27.0, *) else { throw XCTSkip("macOS shows them by itself") }
        let items = StatusMenuLayout.buildMenu(actions: nil).items.filter { $0.image != nil }
        XCTAssertFalse(items.isEmpty)
        XCTAssertTrue(items.allSatisfy { $0.preferredImageVisibility == .visible })
    }

    /// One square for every glyph: titles in one column, rows 30 high.
    func testTheGlyphsShareOneSquareAndFitInIt() throws {
        func images(_ menu: NSMenu) -> [NSImage] { menu.items.flatMap { [$0.image].compactMap { $0 } + ($0.submenu.map(images) ?? []) } }
        let side = ChromeDrawing.statusMenuIconSide, all = images(StatusMenuLayout.buildMenu(actions: nil))
        XCTAssertTrue(all.allSatisfy { $0.size == NSSize(width: side, height: side) })
        for entry in flatten(StatusMenuLayout.entries) {
            guard let symbol = entry.symbol else { continue }
            let glyph = try XCTUnwrap(Icon.image(symbol, symbol, for: .statusMenu))
            XCTAssertLessThanOrEqual(max(glyph.size.width, glyph.size.height), side, symbol)
        }
    }

    func testOpenFromClipboardIsThereWhileAnImageIsCopied() throws {
        let actions = FakeActions(isCloudAvailable: false), menu = StatusMenuLayout.buildMenu(actions: actions)
        let item = try XCTUnwrap(menu.items.first { $0.title == "Open from Clipboard" })
        XCTAssertTrue(item.isHidden)
        actions.canOpenFromClipboard = true
        StatusMenuLayout.update(menu)
        XCTAssertFalse(item.isHidden)
        XCTAssertEqual(item.keyEquivalent, "v")
        menu.performActionForItem(at: menu.index(of: item))
        XCTAssertEqual(actions.annotateFromClipboardCount, 1)
        actions.canOpenFromClipboard = false
        StatusMenuLayout.update(menu)
        XCTAssertTrue(item.isHidden)
    }

    func testRecentUploadsAreThereOnceThereIsOne() throws {
        let actions = FakeActions(isCloudAvailable: true), menu = StatusMenuLayout.buildMenu(actions: actions)
        let item = try XCTUnwrap(menu.items.first { $0.title == "Recently Uploaded" }), list = try XCTUnwrap(item.submenu)
        StatusMenuLayout.update(menu)
        XCTAssertTrue(item.isHidden)
        actions.recentUploads = [RecentUpload(name: "One.png", link: "https://example.com/1"), RecentUpload(name: "Two.png", link: "https://example.com/2")]
        StatusMenuLayout.update(menu)
        XCTAssertFalse(item.isHidden)
        XCTAssertEqual(list.items.map(\.title), ["One.png", "Open “One.png”", "Two.png", "Open “Two.png”", "", "Clear List"])
        XCTAssertTrue(list.items[1].isAlternate); XCTAssertEqual(list.items[1].keyEquivalentModifierMask, .option)
        list.performActionForItem(at: 0); list.performActionForItem(at: 3)
        XCTAssertEqual(actions.copiedLinks, ["https://example.com/1"]); XCTAssertEqual(actions.openedLinks, ["https://example.com/2"])
        list.performActionForItem(at: 5)
        StatusMenuLayout.update(menu)
        XCTAssertTrue(item.isHidden)
    }

    func testAnImageOnTheClipboardIsSeen() throws {
        let pasteboard = makeTestPasteboard()
        XCTAssertFalse(ImageImporter.hasImage(on: pasteboard))
        pasteboard.clearContents(); pasteboard.setString("words", forType: .string)
        XCTAssertFalse(ImageImporter.hasImage(on: pasteboard))
        pasteboard.clearContents()
        pasteboard.setData(try XCTUnwrap(NSBitmapImageRep(cgImage: makeTestImage(width: 4, height: 4)).representation(using: .png, properties: [:])), forType: .png)
        XCTAssertTrue(ImageImporter.hasImage(on: pasteboard))
        pasteboard.clearContents()
    }

    func testScrollingCaptureIsInTheMenu() {
        let actions = FakeActions(isCloudAvailable: false), menu = StatusMenuLayout.buildMenu(actions: actions)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Scrolling Capture"))
        XCTAssertEqual(actions.scrollingCaptureCount, 1)
    }

    func testBuiltMenuHasImagesAndNoVersionLine() {
        let menu = StatusMenuLayout.buildMenu(actions: nil)
        let items = menu.items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(items.filter { $0.image == nil }.count, 4, "About, Welcome Guide, Settings and Quit")
        XCTAssertTrue(items.compactMap(\.image).allSatisfy(\.isTemplate))
        XCTAssertFalse(menu.items.contains { $0.title.hasPrefix("Not Boring Screenshot ") })
        XCTAssertEqual(menu.items.first { $0.title == "Settings…" }?.keyEquivalent, ",")
        XCTAssertEqual(menu.items.first { $0.title == "Quit" }?.keyEquivalent, "q")
    }

    func testTheAppMenuSaysOnlyQuitToo() {
        let quit = MainMenu.build(actions: FakeActions(isCloudAvailable: false)).items.first?.submenu?.items.last
        XCTAssertEqual(quit?.title, "Quit")
        XCTAssertEqual(quit?.keyEquivalent, "q")
    }
}
