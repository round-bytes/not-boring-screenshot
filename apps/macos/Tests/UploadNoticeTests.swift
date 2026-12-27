import AppKit
import XCTest
@testable import NotBoringScreenshot

/// How an upload's end is told: on the capture's card when a card on screen
/// shows it, else by a notice. Never both, and nothing is kept for a card
/// that is not there. Every way an upload starts without a card ends here:
/// "Capture Area & Upload" and an after-capture Upload without the overlay
/// hand the capture to `upload` and present no card (`CaptureCoordinatorTests`
/// shows that hand-off); the editor uploads a capture whose card is gone; a
/// card is closed while its capture uploads.
@MainActor
final class UploadNoticeTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pasteboard: NSPasteboard!
    private var drive: FakeDestination!
    private var env: AppEnvironment!

    override func setUp() async throws {
        tmp = try makeTempFolder("UploadNoticeTests")
        suiteName = "UploadNoticeTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        pasteboard = makeTestPasteboard()
        drive = FakeDestination()
        env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: true,
                             uploadDestinations: UploadDestinations(googleDrive: drive, notBoringCloud: FakeDestination(.notBoringCloud)),
                             historyRoot: tmp.appendingPathComponent("History"), captureRoot: tmp.appendingPathComponent("Captures"))
        env.pasteboard = pasteboard
    }

    override func tearDown() async throws {
        drive.readiness.open()
        drive.finish.open()
        await env.uploads?.settled()
        env.quickAccess.closeAll()
        env.settingsWindow.close()
        env = nil
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    private func capture() throws -> Capture {
        let file = tmp.appendingPathComponent("\(UUID().uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1, to: file)
        return Capture(id: UUID(), fileURL: file, pixelSize: CGSize(width: 40, height: 30), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil)
    }

    private func untilHeld() async {
        let held = expectation(description: "the upload is held")
        drive.onUploadHeld = { held.fulfill() }
        await fulfillment(of: [held], timeout: 5)
        drive.onUploadHeld = nil
    }

    /// The notice shown last: its title and the line under it.
    private var notice: [String]? { env.notices.panel.map { [$0.title, $0.preview] } }

    private func card(_ c: Capture) throws -> ThumbnailView { try XCTUnwrap(env.quickAccess.panels[c.id]?.thumbnail) }

    // MARK: No card

    func testAnUploadWithNoCardEndsInANotice() async throws {
        let c = try capture()
        env.upload(c)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Link copied", ""])
        XCTAssertEqual(pasteboard.string(forType: .string), "https://example.com/s/one")
        XCTAssertNil(env.quickAccess.status(for: c.id), "nothing kept for a card that is not there")
        XCTAssertFalse(env.quickAccess.contains(id: c.id), "no card is made for it")

        drive.result = .success(UploadedFile(link: "https://example.com/s/two", isPublic: false))
        let second = try capture()
        env.upload(second)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Link copied", "The link is private."])
        XCTAssertNil(env.quickAccess.status(for: second.id))
    }

    func testAFailureWithNoCardEndsInANotice() async throws {
        let c = try capture()
        drive.result = .failure(CloudError.Network("unreachable"))
        env.upload(c)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Upload failed", "No connection. Try again."])
        XCTAssertNil(env.quickAccess.status(for: c.id))
        XCTAssertFalse(env.settingsWindow.isOpen)
    }

    func testNotReadyOrReconnectWithNoCardSayWhyAndOpenSettings() async throws {
        drive.ready = false
        let c = try capture()
        env.upload(c)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Upload failed", "Connect a cloud in Settings"])
        XCTAssertNil(env.quickAccess.status(for: c.id))
        XCTAssertTrue(env.settingsWindow.isOpen)
        XCTAssertEqual(env.settingsWindow.selectedTabIdentifier, SettingsTab.cloud.rawValue)
        env.settingsWindow.close()

        drive.ready = true
        drive.result = .failure(CloudError.ReconnectRequired)
        let second = try capture()
        env.upload(second)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Upload failed", "Google Drive needs to be reconnected"])
        XCTAssertTrue(env.settingsWindow.isOpen)
    }

    func testAnEditorUploadWhoseCardIsGoneEndsInANotice() async throws {
        let c = try capture()
        env.editorUpload(c)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Link copied", ""])
        XCTAssertNil(env.quickAccess.status(for: c.id))

        drive.result = .failure(CloudError.TooLarge)
        let second = try capture()
        env.editorUpload(second)
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Upload failed", "Too large for this server."])
        XCTAssertNil(env.quickAccess.status(for: second.id))
    }

    func testACardClosedWhileItUploadsGetsANoticeInstead() async throws {
        for result: Result<UploadedFile, Error> in [.success(UploadedFile(link: "https://example.com/s/one", isPublic: true)),
                                                     .failure(CloudError.QuotaExceeded)] {
            drive.result = result
            drive.finish.close()
            let c = try capture()
            env.quickAccess.present(c)
            env.quickAccess.thumbnailUpload(c.id)
            await untilHeld()
            env.quickAccess.close(id: c.id)
            drive.finish.open()
            await env.uploads?.settled()
            switch result {
            case .success: XCTAssertEqual(notice, ["Link copied", ""])
            case .failure: XCTAssertEqual(notice, ["Upload failed", "Google Drive is full."])
            }
            XCTAssertNil(env.quickAccess.status(for: c.id))
            // Brought back, the card shows no old outcome.
            env.quickAccess.restoreRecentlyClosed()
            XCTAssertNil(try card(c).statusText, "\(result)")
            env.quickAccess.closeAll()
        }
    }

    func testWithTheOverlaysHiddenTheOutcomeIsANoticeAndTheCardIsIdle() async throws {
        drive.finish.close()
        let c = try capture()
        env.quickAccess.present(c)
        env.quickAccess.thumbnailUpload(c.id)
        await untilHeld()
        env.quickAccess.toggleVisibility()
        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertEqual(notice, ["Link copied", ""])
        XCTAssertNil(try card(c).statusText, "told once, by the notice")
        XCTAssertNil(env.quickAccess.status(for: c.id))
    }

    // MARK: A card

    func testACardOnScreenShowsTheOutcomeAndNoNoticeComes() async throws {
        for result: Result<UploadedFile, Error> in [.success(UploadedFile(link: "https://example.com/s/one", isPublic: true)),
                                                     .failure(CloudError.UnsupportedType)] {
            drive.result = result
            let c = try capture()
            env.quickAccess.present(c)
            env.quickAccess.thumbnailUpload(c.id)
            await env.uploads?.settled()
            switch result {
            case .success: XCTAssertEqual(try card(c).statusText, "Link copied")
            case .failure: XCTAssertEqual(try card(c).statusText, "This server does not take this kind of file.")
            }
            XCTAssertNil(env.notices.panel, "\(result)")
        }
    }

    /// The after-capture upload starts before the card is presented: the card
    /// shows it from the moment it appears.
    func testACardThatAppearsAfterTheUploadBeganShowsIt() async throws {
        drive.finish.close()
        let c = try capture()
        env.upload(c)
        env.quickAccess.present(c)
        XCTAssertEqual(try card(c).statusText, "Uploading…")
        await untilHeld()
        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertEqual(try card(c).statusText, "Link copied")
        XCTAssertNil(env.notices.panel)
    }
}
