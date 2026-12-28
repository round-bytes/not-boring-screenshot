import AppKit
import AVFoundation
import XCTest
@testable import NotBoringScreenshot

/// A recording is not trimmed and uploaded at the same time: Done puts the
/// trimmed movie in the recording's place, while an upload reads that file
/// part by part.
@MainActor
final class TrimWhileUploadingTests: InAppRecordingCase {
    /// Uploads are on here, to a destination that never leaves the test.
    private var drive: FakeDestination!
    override var uploadDestinations: UploadDestinations? { UploadDestinations(googleDrive: drive, notBoringCloud: drive) }
    private var beeps = 0

    override func setUp() async throws {
        drive = FakeDestination()
        try await super.setUp()
        env.beep = { [weak self] in self?.beeps += 1 }
    }

    override func tearDown() async throws {
        drive.readiness.open()
        drive.finish.open()
        await env.uploads?.settled()
        try await super.tearDown()
    }

    private func opened(_ id: UUID, file: StaticString = #filePath, line: UInt = #line) async throws -> TrimWindowController {
        for _ in 0..<400 where env.openTrim(for: id) == nil { try await Task.sleep(for: .milliseconds(5)) }
        return try XCTUnwrap(env.openTrim(for: id), "no window", file: file, line: line)
    }

    /// Long enough for a window that must not open.
    private func assertNoWindow(_ id: UUID, _ message: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(env.openTrim(for: id), message, file: file, line: line)
    }

    private func command(_ key: String) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0,
                                       context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
    }

    private func menuItem(_ id: UUID, _ title: String, file: StaticString = #filePath, line: UInt = #line) throws -> NSMenuItem {
        try XCTUnwrap(env.quickAccess.thumbnailMenu(id).items.first { $0.title == title }, title, file: file, line: line)
    }

    private func isUploading(_ id: UUID) -> Bool { env.uploads?.isUploading(id) ?? false }

    /// A video of 4 s whose upload is held under way.
    private func uploadingVideo() async throws -> UUID {
        drive.finish.close()
        let id = try await record(.video, seconds: 4)
        env.quickAccess.thumbnailUpload(id)
        XCTAssertTrue(isUploading(id))
        return id
    }

    /// A video of 4 s whose Trim window is writing it, held until `gate` opens.
    private func videoBeingTrimmed() async throws -> (id: UUID, trim: TrimWindowController, gate: UploadGate) {
        let id = try await record(.video, seconds: 4)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        let gate = UploadGate(open: false)
        trim.export = { source, range, isMuted, movie, progress in
            await gate.wait()
            try await MovieExporter.export(source, range: range, muteAudio: isMuted, to: movie, progress: progress)
        }
        trim.trim(.end, to: 2)
        trim.done(nil)
        XCTAssertTrue(trim.isExporting)
        return (id, trim, gate)
    }

    // MARK: While it uploads, no trim

    /// The card's button, ⌘E and the menu's Trim… open no window while the
    /// recording uploads, and all three do again once it has gone up.
    func testAnUploadingRecordingIsNotTrimmedFromItsCard() async throws {
        let id = try await uploadingVideo()
        let card = try card(id)
        XCTAssertFalse(card.allButtons.contains { $0.toolTip == "Trim (⌘E)" }, "the button is under the status")
        env.quickAccess.thumbnailTrim(id)
        try await assertNoWindow(id, "the card's button")
        _ = card.performKeyEquivalent(with: try command("e"))
        try await assertNoWindow(id, "⌘E")
        let item = try menuItem(id, "Trim…")
        XCTAssertFalse(item.isEnabled, "the menu's Trim…")
        XCTAssertEqual(item.toolTip, TrimWindowController.waitsForUpload)

        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertTrue(try menuItem(id, "Trim…").isEnabled, "once it has gone up")
        XCTAssertNil(try menuItem(id, "Trim…").toolTip)
        _ = card.performKeyEquivalent(with: try command("e"))
        _ = try await opened(id)
    }

    /// A Trim window open when the upload starts cannot put a trimmed movie in
    /// the recording's place until the upload ends: Done is dimmed and says
    /// why. Save As, which writes another file, stays.
    func testAnOpenTrimWindowWaitsForTheUpload() async throws {
        let id = try await record(.video, seconds: 4)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        trim.trim(.end, to: 2)
        XCTAssertTrue(trim.topBar.doneButton.isEnabled)

        drive.finish.close()
        env.quickAccess.thumbnailUpload(id)
        let done = trim.topBar.doneButton
        XCTAssertFalse(done.isEnabled, "Done waits for the upload")
        XCTAssertEqual(done.body.toolTip, TrimWindowController.waitsForUpload)
        XCTAssertEqual(done.body.accessibilityLabel(), "Done", "it keeps its name")
        done.performClick()
        trim.done(nil)
        XCTAssertFalse(trim.isExporting, "nothing is written")
        XCTAssertTrue(trim.topBar.saveAsButton.isEnabled, "Save As leaves the recording alone")

        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertTrue(done.isEnabled, "once it has gone up")
        XCTAssertEqual(done.body.toolTip, "Done (⌘↩)")
        trim.done(nil)
        await trim.finish()
        XCTAssertEqual(try card(id).badgeText, "0:02")
    }

    /// A Trim window that opens while the recording uploads waits as well.
    /// After a recording, the upload starts before the Trim window can open.
    func testUploadingAndOpeningTheVideoEditorAfterRecording() async throws {
        drive.finish.close()
        settings.uploadAfterRecording = true; settings.openVideoEditorAfterRecording = true
        let id = try await record(.video, seconds: 4)
        XCTAssertTrue(isUploading(id), "the upload starts first")
        let trim = try await opened(id)
        XCTAssertFalse(trim.topBar.doneButton.isEnabled)
        XCTAssertEqual(trim.topBar.doneButton.body.toolTip, TrimWindowController.waitsForUpload)

        drive.finish.open()
        await env.uploads?.settled()
        XCTAssertTrue(trim.topBar.doneButton.isEnabled)
    }

    // MARK: While a trim is saved, no upload

    /// The card's button, ⌘U and the menu's Upload start nothing while the
    /// Trim window writes the recording; the trimmed one goes up afterwards.
    func testARecordingBeingTrimmedIsNotUploaded() async throws {
        let (id, trim, gate) = try await videoBeingTrimmed()
        let card = try card(id)
        let button = try XCTUnwrap(card.allButtons.first { $0.toolTip == "Upload (⌘U)" })
        button.performClick(nil)
        XCTAssertFalse(isUploading(id), "the card's button")
        _ = card.performKeyEquivalent(with: try command("u"))
        XCTAssertFalse(isUploading(id), "⌘U")
        XCTAssertEqual(beeps, 2, "each is refused aloud")
        let item = try menuItem(id, "Upload")
        XCTAssertFalse(item.isEnabled, "the menu's Upload")
        XCTAssertEqual(item.toolTip, TrimWindowController.uploadWaitsForTrim)
        XCTAssertEqual(drive.uploadCount, 0)

        gate.open()
        await trim.finish()
        XCTAssertTrue(try menuItem(id, "Upload").isEnabled, "once it is saved")
        XCTAssertNil(try menuItem(id, "Upload").toolTip)
        button.performClick(nil)
        XCTAssertTrue(isUploading(id))
        await env.uploads?.settled()
        XCTAssertEqual(drive.uploadCount, 1)
        let length = try await AVURLAsset(url: try XCTUnwrap(drive.lastFile).url).load(.duration).seconds
        XCTAssertEqual(length, 2, accuracy: 0.05, "the trimmed recording")
    }
}
