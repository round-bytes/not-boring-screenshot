import XCTest
@testable import NotBoringScreenshot

final class FileNamingTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC")!
    private var date: Date {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 22; c.hour = 10; c.minute = 30; c.second = 15
        c.timeZone = utc
        return Calendar(identifier: .gregorian).date(from: c)!
    }

    func testFileName() {   // 2026-12-22 10:30:15 UTC, timeZone UTC
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: utc), "Screenshot 2026-12-22 at 10.30.15.png")
    }

    func testFileNameUsesGivenTimeZone() {
        XCTAssertEqual(FileNaming.fileName(for: date, timeZone: TimeZone(secondsFromGMT: 8 * 3600)!), "Screenshot 2026-12-22 at 18.30.15.png")
    }

    func testUniqueURLAddsSuffixBeforeExtension() {  // "… 10.30.15.png" and "… 10.30.15 2.png" exist
        let folder = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        let taken: Set<String> = ["Screenshot 2026-12-22 at 10.30.15.png", "Screenshot 2026-12-22 at 10.30.15 2.png"]
        let url = FileNaming.uniqueURL(in: folder, name: "Screenshot 2026-12-22 at 10.30.15.png") { taken.contains($0.lastPathComponent) }
        XCTAssertEqual(url.lastPathComponent, "Screenshot 2026-12-22 at 10.30.15 3.png")
    }

    func testUniqueURLReturnsNameWhenFree() {
        let folder = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        XCTAssertEqual(FileNaming.uniqueURL(in: folder, name: "a.png") { _ in false }.path, "/tmp/shots/a.png")
    }
}
