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

    func testEveryItemHasASymbol() {
        for entry in flatten(StatusMenuLayout.entries) where entry.title != nil {
            XCTAssertNotNil(entry.symbol, "\(entry.title ?? "") has no symbol")
        }
    }

    func testOrder() {
        let titles = StatusMenuLayout.entries.map { $0.title ?? "---" }
        XCTAssertEqual(titles, [
            "All-In-One", "Scrolling Capture", "Capture Area", "Capture Previous Area", "Capture Fullscreen", "Capture Window", "Self-Timer", "Capture Text",
            "Record Screen", "---",
            "Open…", "Pin to the Screen…", "---",
            "Hide Desktop Icons", "Capture History…", "Overlays", "---",
            "About Not Boring Screenshot…", "Welcome Guide…", "Settings…", "Quit Not Boring Screenshot",
        ])
        guard case let .submenu(_, _, overlays) = StatusMenuLayout.entries[15] else { return XCTFail("Overlays is a submenu") }
        XCTAssertEqual(overlays.compactMap(\.title), [
            "Restore Recently Closed", "Close All Overlays", "Hide/Show Pinned", "Unlock All Pinned", "Close All Pinned",
        ])
    }

    func testScrollingCaptureIsInTheMenu() {
        let actions = FakeActions(isCloudAvailable: false), menu = StatusMenuLayout.buildMenu(actions: actions)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "Scrolling Capture"))
        XCTAssertEqual(actions.scrollingCaptureCount, 1)
    }

    func testBuiltMenuHasImagesAndNoVersionLine() {
        let menu = StatusMenuLayout.buildMenu(actions: nil)
        let items = menu.items.filter { !$0.isSeparatorItem }
        XCTAssertTrue(items.allSatisfy { $0.image != nil && $0.image!.isTemplate })
        XCTAssertFalse(menu.items.contains { $0.title.hasPrefix("Not Boring Screenshot ") })
        XCTAssertEqual(menu.items.first { $0.title == "Settings…" }?.keyEquivalent, ",")
        XCTAssertEqual(menu.items.first { $0.title == "Quit Not Boring Screenshot" }?.keyEquivalent, "q")
    }
}
