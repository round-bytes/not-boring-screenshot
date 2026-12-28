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
            "Open…", "Pin to the Screen…", "---",
            "Capture History…", "Overlays", "---",
            "About Not Boring Screenshot…", "Welcome Guide…", "---",
            "Settings…", "---",
            "Quit",
        ])
        guard case let .submenu(_, _, overlays) = StatusMenuLayout.entries[16] else { return XCTFail("Overlays is a submenu") }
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
