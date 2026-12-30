import AppKit
import AVFoundation
import XCTest
@testable import NotBoringScreenshot

/// Trimming from a recording's card, and what the rest of the app has then.
@MainActor
final class TrimInAppTests: InAppRecordingCase {
    private func opened(_ id: UUID, file: StaticString = #filePath, line: UInt = #line) async throws -> TrimWindowController {
        for _ in 0..<400 where env.openTrim(for: id) == nil { try await Task.sleep(for: .milliseconds(5)) }
        return try XCTUnwrap(env.openTrim(for: id), "no window", file: file, line: line)
    }

    /// Long enough for a window that must not open.
    private func assertNoWindow(_ id: UUID, _ message: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(env.openTrim(for: id), message, file: file, line: line)
    }

    private func menu(_ id: UUID) -> [String] { env.quickAccess.thumbnailMenu(id).items.map(\.title) }

    // MARK: Trimming

    func testSaveReplacesTheSessionFileAndUpdatesTheBadge() async throws {
        let id = try await record(.video, seconds: 4)
        XCTAssertEqual(try card(id).badgeText, "4s")
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        trim.trim(.end, to: 2)
        trim.done(nil)
        await trim.finish()
        XCTAssertEqual(try card(id).badgeText, "2s"); XCTAssertNil(env.openTrim(for: id))
        let capture = try XCTUnwrap(env.quickAccess.capture(id: id)), entry = try XCTUnwrap(env.history.entries.first)
        let length = try await AVURLAsset(url: capture.fileURL).load(.duration).seconds
        XCTAssertEqual(length, 2, accuracy: 0.05)
        // The history has the short one, not the long one.
        XCTAssertEqual(try XCTUnwrap(entry.duration), 2, accuracy: 0.05)
        let kept = tmp.appendingPathComponent("History").appendingPathComponent(try XCTUnwrap(historyFiles.first))
        XCTAssertEqual(historyFiles.count, 1); XCTAssertEqual(try Data(contentsOf: kept), try Data(contentsOf: capture.fileURL))
        // And so has the clipboard.
        env.quickAccess.thumbnailCopy(id)
        let copied = try XCTUnwrap(pasteboard.string(forType: .fileURL).flatMap(URL.init(string:)))
        XCTAssertEqual(try Data(contentsOf: copied), try Data(contentsOf: capture.fileURL))
    }

    /// As for a screenshot that is changed after it was saved: Save puts the
    /// new one in its place.
    func testTrimmedRecordingInvalidatesTheSavedLocation() async throws {
        settings.saveAfterRecording = true
        let id = try await record(.video, seconds: 4), url = try XCTUnwrap(env.quickAccess.capture(id: id)?.savedURL)
        env.trim(try XCTUnwrap(env.quickAccess.capture(id: id)))
        let trim = try await opened(id)
        trim.trim(.end, to: 1)
        trim.done(nil)
        await trim.finish()
        let capture = try XCTUnwrap(env.quickAccess.capture(id: id))
        XCTAssertNil(capture.savedURL); XCTAssertEqual(capture.staleSavedURL, url)
        env.quickAccess.thumbnailSave(id)
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(length, 1, accuracy: 0.05); XCTAssertEqual(saved, ["mp4"], "not a second file")
    }

    /// The copies made for the clipboard and for a drag before it was cut are
    /// not handed out again.
    func testCopyingAndDraggingBeforeAndAfter() async throws {
        settings.copyAfterRecording = true
        let id = try await record(.video, seconds: 4)
        let clipboard = { [pasteboard] in try XCTUnwrap(pasteboard!.string(forType: .fileURL).flatMap(URL.init(string:))) }
        let long = try Data(contentsOf: XCTUnwrap(env.quickAccess.capture(id: id)).fileURL)
        XCTAssertEqual(try Data(contentsOf: clipboard()), long)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(env.quickAccess.thumbnailDragFileURL(id))), long)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        trim.trim(.end, to: 2)
        trim.done(nil)
        await trim.finish()
        let short = try Data(contentsOf: XCTUnwrap(env.quickAccess.capture(id: id)).fileURL)
        XCTAssertNotEqual(short, long)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(env.quickAccess.thumbnailDragFileURL(id))), short)
        env.quickAccess.thumbnailCopy(id)
        XCTAssertEqual(try Data(contentsOf: clipboard()), short)
    }

    /// Auto-close waits while the capture is open in a window, or what comes
    /// out of it would have no card to go to.
    func testTheCardStaysWhileTheWindowIsOpen() async throws {
        settings.autoCloseEnabled = true; settings.autoCloseAction = .saveAndClose
        let id = try await record(.video, seconds: 2)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        scheduler.fireAll()
        XCTAssertTrue(env.quickAccess.isShowing(id: id)); XCTAssertEqual(saved, []); XCTAssertEqual(scheduler.live, [])
        trim.close()
        XCTAssertEqual(scheduler.live.count, 1, "the whole time again")
        scheduler.fireAll()
        XCTAssertFalse(env.quickAccess.isShowing(id: id)); XCTAssertEqual(saved, ["mp4"])
    }

    func testSavingTheCardWhileTheWindowIsOpen() async throws {
        let id = try await record(.video, seconds: 2)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        env.captureDidSave(try XCTUnwrap(env.quickAccess.capture(id: id)).saved(at: folder.appendingPathComponent("Kept.mp4")))
        XCTAssertEqual(trim.capture.savedURL?.lastPathComponent, "Kept.mp4")
    }

    func testOneWindowForEachRecording() async throws {
        let id = try await record(.video, seconds: 2)
        env.quickAccess.thumbnailTrim(id); env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        env.quickAccess.thumbnailTrim(id)
        XCTAssertTrue(env.openTrim(for: id) === trim); XCTAssertEqual(env.trims.count, 1)
        trim.close()
        XCTAssertNil(env.openTrim(for: id)); XCTAssertEqual(env.trims.count, 0)
        env.quickAccess.thumbnailTrim(id)
        let again = try await opened(id)
        XCTAssertFalse(again === trim)
        again.close()
    }

    /// As after annotating: it stays closed, and comes back trimmed.
    func testDoneWithACardThatWasClosed() async throws {
        let id = try await record(.video, seconds: 4)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        env.quickAccess.close(id: id)
        trim.trim(.end, to: 2)
        trim.done(nil)
        await trim.finish()
        XCTAssertFalse(env.quickAccess.isShowing(id: id))
        env.quickAccess.restoreRecentlyClosed()
        XCTAssertEqual(try card(id).badgeText, "2s")
    }

    func testDoneShowsOneThatNeverHadACard() async throws {
        settings.showOverlayAfterRecording = false; settings.openVideoEditorAfterRecording = true
        let id = try await record(.video, seconds: 4)
        let trim = try await opened(id)
        XCTAssertFalse(env.quickAccess.contains(id: id))
        trim.trim(.end, to: 2)
        trim.done(nil)
        await trim.finish()
        XCTAssertEqual(try card(id).badgeText, "2s")
    }

    /// The history hands out the window's own capture: a second copy of the
    /// file would take the place of the one being trimmed.
    func testUsingItFromTheHistoryWhileTheWindowIsOpen() async throws {
        settings.showOverlayAfterRecording = false; settings.openVideoEditorAfterRecording = true
        let id = try await record(.video, seconds: 2)
        let trim = try await opened(id)
        let number = { try FileManager.default.attributesOfItem(atPath: trim.capture.fileURL.path)[.systemFileNumber] as? Int }
        let before = try number()
        env.perform(.restore, on: try XCTUnwrap(env.history.entries.first))
        XCTAssertTrue(env.quickAccess.isShowing(id: id)); XCTAssertEqual(try number(), before)
    }

    func testDeletingTheRecordingClosesTheWindow() async throws {
        let id = try await record(.video, seconds: 2)
        env.quickAccess.thumbnailTrim(id)
        _ = try await opened(id)
        let delete = try XCTUnwrap(env.quickAccess.thumbnailMenu(id).items.first { $0.title == "Delete" })
        _ = delete.target?.perform(delete.action, with: delete)
        XCTAssertNil(env.openTrim(for: id)); XCTAssertEqual(env.history.entries.count, 0)
    }

    func testDeletingItWhileTheWindowOpensLeavesNoWindow() async throws {
        let id = try await record(.video, seconds: 2)
        env.quickAccess.thumbnailTrim(id)
        let delete = try XCTUnwrap(env.quickAccess.thumbnailMenu(id).items.first { $0.title == "Delete" })
        _ = delete.target?.perform(delete.action, with: delete)
        try await assertNoWindow(id, "it is gone")
        XCTAssertEqual(errors.messages, [], "nor a word about a file that is missing")
    }

    func testAFileThatIsGoneIsSaid() async throws {
        let id = try await record(.video, seconds: 2)
        try FileManager.default.removeItem(at: XCTUnwrap(env.quickAccess.capture(id: id)).fileURL)
        env.quickAccess.thumbnailTrim(id)
        try await assertNoWindow(id, "there is nothing to trim")
        XCTAssertEqual(errors.messages.count, 1)
        // Asked again, it says so again.
        env.quickAccess.thumbnailTrim(id)
        try await assertNoWindow(id, "still nothing")
        XCTAssertEqual(errors.messages.count, 2)
    }

    /// What was asked for is there before the app goes.
    func testQuittingWaitsForTheTrimmedRecording() async throws {
        let id = try await record(.video, seconds: 4)
        env.quickAccess.thumbnailTrim(id)
        let trim = try await opened(id)
        XCTAssertEqual(env.shouldTerminate(reply: {}), .terminateNow, "an open window alone does not hold it up")
        trim.trim(.start, to: 1)
        trim.done(nil)
        let done = expectation(description: "reply")
        XCTAssertEqual(env.shouldTerminate(reply: { done.fulfill() }), .terminateLater)
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(try XCTUnwrap(env.history.entries.first?.duration), 3, accuracy: 0.05)
    }

    // MARK: Who has it

    func testTheCardOfAVideoHasTrim() async throws {
        let id = try await record(.video), card = try card(id)
        XCTAssertEqual(card.allButtons.compactMap(\.toolTip), ["Copy (⌘C)", "Save (⌘S)", "Close (⌘W)", "Trim (⌘E)", "Preview (Space)"])
        XCTAssertEqual(menu(id), ["Copy", "Save", "Save As…", "", "Trim…", "", "Delete", "Close", "Close All"])
        XCTAssertTrue(card.performKeyEquivalent(with: keyEvent("e", .command)))
        _ = try await opened(id)
    }

    func testGIFsHaveNoTrimAction() async throws {
        settings.openVideoEditorAfterRecording = true
        let id = try await record()
        for state in ["being made", "made"] {
            XCTAssertFalse(menu(id).contains("Trim…"), state)
            XCTAssertFalse(try card(id).allButtons.contains { $0.toolTip == "Trim (⌘E)" && !$0.isHidden }, state)
            XCTAssertFalse(try card(id).performKeyEquivalent(with: keyEvent("e", .command)), state)
            env.quickAccess.thumbnailTrim(id)
            env.trim(try XCTUnwrap(env.quickAccess.capture(id: id)).media == .gif ? try XCTUnwrap(env.quickAccess.capture(id: id)) : Self.gif)
            try await assertNoWindow(id, state)
            await made(id)
        }
    }

    private static let gif = Capture(id: UUID(), fileURL: URL(fileURLWithPath: "/none.gif"), pixelSize: .zero, scale: 1, kind: .recording, screenRect: nil,
                                     displayID: 1, createdAt: Date(), media: .gif)

    /// One that could not be made is a video, and is trimmed like one. Its
    /// window does not open by itself: nobody asked for a video.
    func testAGIFThatFailedCanBeTrimmed() async throws {
        settings.openVideoEditorAfterRecording = true
        encoder.error = FakeGIFEncoder.Broken()
        let id = try await record()
        await made(id)
        try await assertNoWindow(id, "by itself")
        XCTAssertTrue(menu(id).contains("Trim…")); XCTAssertTrue(try card(id).allButtons.contains { $0.toolTip == "Trim (⌘E)" && !$0.isHidden })
        env.quickAccess.thumbnailTrim(id)
        _ = try await opened(id)
    }

    // MARK: By itself

    func testOpenEditorAfterRecordingFollowsTheSetting() async throws {
        XCTAssertFalse(settings.openVideoEditorAfterRecording)
        let plain = try await record(.video)
        try await assertNoWindow(plain, "off")
        settings.openVideoEditorAfterRecording = true
        XCTAssertTrue(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).openVideoEditorAfterRecording)
        clock.advance(1)
        try await film(.video)
        let id = try XCTUnwrap(env.history.entries.first { $0.id != plain }?.id)
        _ = try await opened(id)
        XCTAssertTrue(env.quickAccess.isShowing(id: id), "beside its thumbnail")
    }

    func testItsPlaceInTheTable() {
        XCTAssertEqual(AfterCaptureAction.openVideoEditor.title, "Open Video Editor")
        XCTAssertNil(AfterCaptureAction.openVideoEditor.setting); XCTAssertEqual(AfterCaptureAction.openVideoEditor.recordingSetting, \.openVideoEditorAfterRecording)
        XCTAssertEqual(AfterCaptureAction.rows(isCloudAvailable: false).last, .openVideoEditor)
        settings.openVideoEditorAfterRecording = true
        XCTAssertFalse(AfterCaptureAction.checked(in: settings, isCloudAvailable: true).contains(.openVideoEditor), "never for a screenshot")
    }
}
