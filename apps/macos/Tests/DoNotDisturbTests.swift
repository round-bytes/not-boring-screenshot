import XCTest
@testable import NotBoringScreenshot

/// What a fake was asked, in order.
@MainActor
final class FakeFocus: FocusControlling {
    private(set) var asked: [Bool] = []
    var works = true

    func setDoNotDisturb(_ on: Bool) async -> Bool {
        asked.append(on)
        return works
    }
}
