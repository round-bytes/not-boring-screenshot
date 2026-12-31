import AppKit
import XCTest
@testable import Openshot

/// Lets a fake's step wait until the test opens it.
@MainActor
final class UploadGate {
    private(set) var isOpen: Bool
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(open: Bool) { isOpen = open }

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.resume() }
    }

    func close() { isOpen = false }
}

/// A flag set from any thread.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// A destination the test drives: what readiness says, the progress it
/// reports from a background thread, and the result. Readiness and the end of
/// an upload can each be held until the test opens their gate. Never touches
/// the network or the Keychain.
@MainActor
final class FakeDestination: UploadDestination {
    var ready = true
    var progressSteps: [Double] = []
    /// Known before the first byte is sent.
    var earlyLink: String?
    var result: Result<UploadedFile, Error> = .success(UploadedFile(link: "https://example.com/s/one", isPublic: true))
    /// `isReady()` waits for it.
    let readiness = UploadGate(open: true)
    /// `upload` waits for it once its progress is reported.
    let finish = UploadGate(open: true)
    var onReadinessAsked: (() -> Void)?
    /// Called once the progress is reported, while `finish` holds the upload.
    var onUploadHeld: (() -> Void)?
    private(set) var readinessCount = 0
    private(set) var uploadCount = 0
    private(set) var returnedCount = 0
    private(set) var lastFile: UploadFile?
    private(set) var lastMakePublic: Bool?
    private(set) var lastProgress: (@Sendable (Double) -> Void)?
    private(set) var lastToken: CancelToken?
    /// The file was there when the upload began, and when it was held.
    private(set) var fileWasThere: [Bool] = []
    /// The upload's task was cancelled while it was held.
    let sawCancel = Flag()

    func isReady() async -> Bool {
        readinessCount += 1
        onReadinessAsked?()
        await readiness.wait()
        return ready
    }

    func upload(_ file: UploadFile, makePublic: Bool, progress: @escaping @Sendable (Double) -> Void,
                cancel: CancelToken) async throws -> UploadedFile {
        uploadCount += 1
        lastFile = file
        lastMakePublic = makePublic
        lastProgress = progress
        lastToken = cancel
        fileWasThere.append(FileManager.default.fileExists(atPath: file.url.path))
        // As the core does: from another thread, before the call returns.
        let steps = progressSteps, early = earlyLink
        await withCheckedContinuation { reported in
            DispatchQueue.global().async {
                if let early { file.onLink?(early) }
                steps.forEach(progress)
                reported.resume()
            }
        }
        onUploadHeld?()
        let cancelled = sawCancel
        await withTaskCancellationHandler {
            await finish.wait()
        } onCancel: {
            cancelled.set()
        }
        fileWasThere.append(FileManager.default.fileExists(atPath: file.url.path))
        returnedCount += 1
        return try result.get()
    }
}

/// The upload of a capture: readiness, progress, the link on the clipboard,
/// the messages, and cancel.
@MainActor
final class UploadCoordinatorTests: XCTestCase {
    private var tmp: URL!
    private var suiteName: String!
    private var settings: AppSettings!
    private var pb: NSPasteboard!
    private var actions: CaptureActions!
    private var store: CaptureStore!
    private var fake: FakeDestination!
    private var coordinator: UploadCoordinator!
    private var statuses: [CardStatus] = []
    private var statusIDs: [UUID] = []
    private var settingsOpened = 0
    private var gifsBeingMade: Set<UUID> = []
    private let link = "https://drive.google.com/file/d/F1/view"

    override func setUp() async throws {
        tmp = try makeTempFolder("UploadCoordinatorTests")
        suiteName = "UploadCoordinatorTests.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        pb = makeTestPasteboard()
        actions = CaptureActions(settings: settings, pasteboard: pb, savePanel: FakeSavePanel())
        store = CaptureStore(root: tmp.appendingPathComponent("Captures"))
        fake = FakeDestination()
        statuses = []
        statusIDs = []
        settingsOpened = 0
        gifsBeingMade = []
        coordinator = UploadCoordinator(
            destination: fake,
            settings: settings, pasteboard: pb,
            setStatus: { [unowned self] status, id in statuses.append(status); statusIDs.append(id) },
            showCloudSettings: { [unowned self] in settingsOpened += 1 },
            actions: actions, store: store, isBeingMade: { [unowned self] in gifsBeingMade.contains($0) })
    }

    override func tearDown() async throws {
        fake?.readiness.open()
        fake?.finish.open()
        await coordinator?.settled()
        coordinator = nil
        pb.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    // MARK: Helpers

    private func screenshot(saved name: String? = nil) throws -> Capture {
        let id = UUID()
        let file = tmp.appendingPathComponent("\(id.uuidString).png")
        try ImageFileWriter.writePNG(makeTestImage(width: 40, height: 30), scale: 1, to: file)
        var savedURL: URL?
        if let name {
            savedURL = tmp.appendingPathComponent(name)
            try FileManager.default.copyItem(at: file, to: try XCTUnwrap(savedURL))
        }
        return Capture(id: id, fileURL: file, pixelSize: CGSize(width: 40, height: 30), scale: 1, kind: .area,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: savedURL)
    }

    private func recording(_ media: MediaType) throws -> Capture {
        let id = UUID()
        let file = tmp.appendingPathComponent("\(id.uuidString).\(media.fileExtension)")
        try Data("a recording".utf8).write(to: file)
        return Capture(id: id, fileURL: file, pixelSize: CGSize(width: 640, height: 360), scale: 2, kind: .recording,
                       screenRect: nil, displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil, media: media, duration: 3)
    }

    /// Runs one upload to its end.
    private func uploadToTheEnd(_ capture: Capture) async {
        coordinator.upload(capture)
        await coordinator.settled()
    }

    /// Until the fake holds the upload, once its progress is reported.
    private func untilHeld(_ destination: FakeDestination) async {
        let held = expectation(description: "the upload is held")
        destination.onUploadHeld = { held.fulfill() }
        await fulfillment(of: [held], timeout: 5)
        destination.onUploadHeld = nil
    }

    /// Until the fake is asked whether it is ready.
    private func untilAsked(_ destination: FakeDestination) async {
        let asked = expectation(description: "readiness is asked")
        destination.onReadinessAsked = { asked.fulfill() }
        await fulfillment(of: [asked], timeout: 5)
        destination.onReadinessAsked = nil
    }

    /// Whether `token` is raised within a few seconds, asked off the main
    /// thread as the core's calls must be.
    private static func untilRaised(_ token: CancelToken) async -> Bool {
        await Task.detached {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if token.isCancelled() { return true }
                await Task.yield()
            }
            return token.isCancelled()
        }.value
    }

    /// Reports `fraction` from a background thread, the way the core does, and
    /// returns once the main thread has handled whatever it sent there.
    private func reportLate(_ fraction: Double, through progress: (@Sendable (Double) -> Void)?) async throws {
        let progress = try XCTUnwrap(progress)
        await withCheckedContinuation { handled in
            DispatchQueue.global().async {
                progress(fraction)
                DispatchQueue.main.async { handled.resume() }
            }
        }
    }

    // MARK: Success

    func testSuccessReportsProgressThenDoneAndCopiesLink() async throws {
        pb.clearContents()
        pb.setString("something else", forType: .string)
        fake.progressSteps = [0.5, 1.0]
        fake.result = .success(UploadedFile(link: link, isPublic: true))
        let capture = try screenshot()
        await uploadToTheEnd(capture)
        XCTAssertEqual(statuses, [.uploading(0), .uploading(0.5), .uploading(1.0), .done(link: link, isPublic: true)])
        XCTAssertEqual(Set(statusIDs), [capture.id])
        XCTAssertEqual(pb.string(forType: .string), link)
        XCTAssertEqual(pb.pasteboardItems?.count, 1, "the link alone")
        XCTAssertNil(pb.data(forType: .png))
        XCTAssertEqual(settingsOpened, 0)
        XCTAssertFalse(coordinator.isUploading(capture.id))
    }

    // MARK: Link first

    /// The link is on the clipboard while the file is still being sent, and
    /// what was copied meanwhile is left alone.
    func testTheLinkIsCopiedWhenTheUploadStarts() async throws {
        settings.copyLinkWhenUploadStarts = true
        var told = 0
        coordinator.onEarlyLink = { told += 1 }
        fake.earlyLink = link; fake.result = .success(UploadedFile(link: link, isPublic: true)); fake.progressSteps = [0.5]
        fake.finish.close()
        coordinator.upload(try screenshot())
        await untilHeld(fake)
        try await reportLate(0.6, through: fake.lastProgress)
        XCTAssertEqual(pb.string(forType: .string), link); XCTAssertEqual(told, 1)
        pb.clearContents(); pb.setString("copied since", forType: .string)
        fake.finish.open()
        await coordinator.settled()
        XCTAssertEqual(pb.string(forType: .string), "copied since")
        XCTAssertEqual(statuses.last, .done(link: link, isPublic: true))
    }

    func testALinkThatWillNotOpenIsTakenBack() async throws {
        settings.copyLinkWhenUploadStarts = true
        fake.earlyLink = link; fake.result = .failure(CloudError.Network("gone")); fake.progressSteps = [0.5]
        fake.finish.close()
        coordinator.upload(try screenshot())
        await untilHeld(fake)
        try await reportLate(0.6, through: fake.lastProgress)
        XCTAssertEqual(pb.string(forType: .string), link)
        fake.finish.open()
        await coordinator.settled()
        XCTAssertNil(pb.string(forType: .string), "after a failure")
        fake.finish.close()
        let other = try screenshot()
        coordinator.upload(other)
        await untilHeld(fake)
        try await reportLate(0.6, through: fake.lastProgress)
        XCTAssertEqual(pb.string(forType: .string), link)
        coordinator.cancel(id: other.id)
        XCTAssertNil(pb.string(forType: .string), "after a cancel")
        XCTAssertEqual(settings.recentUploads, [])
    }

    func testTheLinkIsNotAskedForEarlyByDefault() async throws {
        await uploadToTheEnd(try screenshot())
        XCTAssertNil(fake.lastFile?.onLink)
    }

    // MARK: Quality and the list

    func testAnOptimizedScreenshotGoesUpAsAWebPOnlyWhenThatIsSmaller() async throws {
        settings.uploadQuality = .optimized
        let capture = try screenshot(saved: "Large.png")
        // Far larger than the same picture as WebP.
        var bytes = try Data(contentsOf: capture.fileURL); bytes.append(Data(count: 200_000))
        try bytes.write(to: try XCTUnwrap(capture.savedURL)); try bytes.write(to: capture.fileURL)
        await uploadToTheEnd(capture)
        let file = try XCTUnwrap(fake.lastFile)
        XCTAssertEqual(file.name, "Large.webp"); XCTAssertEqual(file.mimeType, "image/webp")
        XCTAssertEqual(fake.fileWasThere, [true, true])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path), "removed afterwards")
        let tiny = tmp.appendingPathComponent("tiny.png")
        try ImageFileWriter.writePNG(makeTestImage(width: 1, height: 1), scale: 1, to: tiny)
        await uploadToTheEnd(Capture(id: UUID(), fileURL: tiny, pixelSize: CGSize(width: 1, height: 1), scale: 1, kind: .area, screenRect: nil,
                                     displayID: CGMainDisplayID(), createdAt: Date(), savedURL: nil))
        XCTAssertNotNil(fake.lastFile)
        await uploadToTheEnd(try recording(.video))
        XCTAssertEqual(fake.lastFile?.mimeType, "video/mp4", "a recording goes as it is")
    }

    func testUploadsAreListedNewestFirst() async throws {
        for number in 1...7 {
            fake.result = .success(UploadedFile(link: "https://example.com/\(number)", isPublic: true))
            await uploadToTheEnd(try screenshot(saved: "\(number).png"))
        }
        XCTAssertEqual(settings.recentUploads.map(\.name), ["7.png", "6.png", "5.png", "4.png", "3.png"])
        XCTAssertEqual(AppSettings(defaults: UserDefaults(suiteName: suiteName)!).recentUploads, settings.recentUploads, "kept")
        XCTAssertEqual(settings.recentUploads[2].added(to: settings.recentUploads).map(\.name), ["5.png", "7.png", "6.png", "4.png", "3.png"])
    }

    func testPrivateResultIsReportedAsPrivate() async throws {
        fake.result = .success(UploadedFile(link: link, isPublic: false))
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(statuses.last, .done(link: link, isPublic: false))
        XCTAssertEqual(pb.string(forType: .string), link)
    }

    // MARK: Not ready and failures

    func testNotReadyOpensCloudSettingsAndDoesNotUpload() async throws {
        fake.ready = false
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(fake.uploadCount, 0)
        XCTAssertEqual(settingsOpened, 1)
        XCTAssertEqual(statuses, [.uploading(0), .failed("Connect a cloud in Settings")], "uploading from the press")
    }

    func testReconnectRequiredOpensCloudSettingsAndNamesTheDestination() async throws {
        fake.result = .failure(CloudError.ReconnectRequired)
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(statuses.last, .failed("Google Drive needs to be reconnected"))
        XCTAssertEqual(settingsOpened, 1)
    }

    func testARejectedClientFailsAsAReconnectDoes() async throws {
        fake.result = .failure(CloudError.ClientRejected)
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(statuses.last, .failed("Google Drive needs to be reconnected"))
        XCTAssertEqual(settingsOpened, 1, "Settings opens, where the client ID and secret are")
        XCTAssertEqual(UploadCoordinator.failure(for: CloudError.ClientRejected).message,
                       UploadCoordinator.failure(for: CloudError.ReconnectRequired).message)
    }

    func testEachRefusalHasItsOwnMessage() async throws {
        let cases: [(Error, String)] = [
            (CloudError.QuotaExceeded, "Google Drive is full."),
            (CloudError.Network("dns lookup failed for a host"), "No connection. Try again."),
            (CloudError.Server(status: 500, message: "a payload that is never shown"), "Upload failed."),
            (CloudError.Io("a path that is never shown"), "Upload failed."),
            (CloudError.Store("keychain status -1"), "Upload failed."),
            (CocoaError(.fileReadNoSuchFile), "Upload failed."),
        ]
        for (error, message) in cases {
            fake.result = .failure(error)
            await uploadToTheEnd(try screenshot())
            XCTAssertEqual(statuses.last, .failed(message), "\(error)")
        }
        XCTAssertEqual(settingsOpened, 0, "none of these is about the account")
    }

    func testNotConnectedOrCancelledByTheCoreIsTreatedAsNotReady() async throws {
        for error in [CloudError.NotConnected, .NotConfigured, .Cancelled] {
            statuses = []
            fake.result = .failure(error)
            await uploadToTheEnd(try screenshot())
            XCTAssertEqual(statuses, [.uploading(0), .failed("Connect a cloud in Settings")], "\(error)")
        }
        XCTAssertEqual(settingsOpened, 3)
    }

    func testNetworkErrorEndsInFailedNotUploading() async throws {
        fake.progressSteps = [0.3]
        fake.result = .failure(CloudError.Network("timed out"))
        let capture = try screenshot()
        await uploadToTheEnd(capture)
        if case .failed = statuses.last {} else { XCTFail("ended in \(String(describing: statuses.last))") }
        XCTAssertFalse(coordinator.isUploading(capture.id))
        XCTAssertNil(pb.string(forType: .string), "nothing copied")
    }

    // MARK: Cancel

    func testCancelReturnsToIdleAtOnce() async throws {
        fake.finish.close()
        let capture = try screenshot()
        coordinator.upload(capture)
        await untilHeld(fake)
        XCTAssertEqual(statuses, [.uploading(0)])
        coordinator.cancel(id: capture.id)
        XCTAssertEqual(statuses, [.uploading(0), .idle])
        XCTAssertEqual(fake.returnedCount, 0, "the destination's call has not returned yet")
        XCTAssertTrue(fake.sawCancel.isSet, "the call is told to stop")
        let token = try XCTUnwrap(fake.lastToken)
        let raised = await Self.untilRaised(token)
        XCTAssertTrue(raised, "the core's cancel token is raised")
        XCTAssertFalse(coordinator.isUploading(capture.id))
        fake.finish.open()
        await coordinator.settled()
        XCTAssertEqual(fake.returnedCount, 1)
    }

    func testALateSuccessAfterCancelIsIgnored() async throws {
        pb.clearContents()
        pb.setString("kept", forType: .string)
        fake.finish.close()
        fake.result = .success(UploadedFile(link: link, isPublic: true))
        let capture = try screenshot()
        coordinator.upload(capture)
        await untilHeld(fake)
        coordinator.cancel(id: capture.id)
        fake.finish.open()
        await coordinator.settled()
        try await reportLate(0.9, through: fake.lastProgress)
        XCTAssertEqual(statuses, [.uploading(0), .idle], "no .done, and no progress after the cancel")
        XCTAssertEqual(pb.string(forType: .string), "kept", "the clipboard is untouched")
        XCTAssertEqual(settingsOpened, 0)
    }

    func testAfterCancelTheSameCaptureCanBeUploadedAgain() async throws {
        fake.finish.close()
        let capture = try screenshot()
        coordinator.upload(capture)
        await untilHeld(fake)
        coordinator.cancel(id: capture.id)
        coordinator.upload(capture)
        XCTAssertTrue(coordinator.isUploading(capture.id), "a new upload starts while the old call winds down")
        fake.finish.open()
        await coordinator.settled()
        XCTAssertEqual(fake.uploadCount, 2)
        XCTAssertEqual(statuses.last, .done(link: "https://example.com/s/one", isPublic: true))
        XCTAssertEqual(statuses.filter { $0 == .idle }.count, 1)
    }

    func testSecondUploadOfSameCaptureWhileRunningIsIgnored() async throws {
        fake.finish.close()
        let capture = try screenshot()
        coordinator.upload(capture)
        await untilHeld(fake)
        coordinator.upload(capture)
        fake.finish.open()
        await coordinator.settled()
        XCTAssertEqual(fake.uploadCount, 1)
        XCTAssertEqual(fake.readinessCount, 1)
        XCTAssertEqual(statuses, [.uploading(0), .done(link: "https://example.com/s/one", isPublic: true)])
    }

    func testASecondPressWhileReadinessIsStillBeingAskedStartsNothing() async throws {
        fake.readiness.close()
        let capture = try screenshot()
        coordinator.upload(capture)
        await untilAsked(fake)
        XCTAssertEqual(statuses, [.uploading(0)], "it shows as uploading from the press, while readiness is asked")
        XCTAssertTrue(coordinator.isUploading(capture.id), "it counts as uploading from the press")
        coordinator.upload(capture)
        fake.readiness.open()
        await coordinator.settled()
        XCTAssertEqual(fake.readinessCount, 1)
        XCTAssertEqual(fake.uploadCount, 1)
    }

    func testCancelWhileReadinessIsBeingAskedEndsInIdleAndUploadsNothing() async throws {
        fake.readiness.close()
        let capture = try screenshot()
        coordinator.upload(capture)
        await untilAsked(fake)
        coordinator.cancel(id: capture.id)
        XCTAssertEqual(statuses, [.uploading(0), .idle])
        fake.readiness.open()
        await coordinator.settled()
        XCTAssertEqual(fake.uploadCount, 0)
        XCTAssertEqual(statuses, [.uploading(0), .idle])
        XCTAssertEqual(settingsOpened, 0)

        // Not ready, cancelled meanwhile: nothing about Settings either.
        fake.ready = false
        fake.readiness.close()
        let other = try screenshot()
        coordinator.upload(other)
        await untilAsked(fake)
        coordinator.cancel(id: other.id)
        fake.readiness.open()
        await coordinator.settled()
        XCTAssertEqual(settingsOpened, 0)
        XCTAssertEqual(statuses, [.uploading(0), .idle, .uploading(0), .idle])
    }

    func testProgressNeverGoesDownAndLateProgressIsDropped() async throws {
        fake.progressSteps = [0.6, 0.3, 0.6, 0.8, 1.4, -1]
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(statuses, [.uploading(0), .uploading(0.6), .uploading(0.8), .uploading(1), .done(link: "https://example.com/s/one", isPublic: true)])
        try await reportLate(1, through: fake.lastProgress)
        XCTAssertEqual(statuses.count, 5, "a fraction after the end is dropped")
    }

    func testProgressArrivesOnTheMainThread() async throws {
        var onMain: [Bool] = []
        let capture = try screenshot()
        coordinator = UploadCoordinator(destination: fake, settings: settings, pasteboard: pb,
                                        setStatus: { _, _ in onMain.append(Thread.isMainThread) }, showCloudSettings: {},
                                        actions: actions, store: store)
        fake.progressSteps = [0.2, 0.4]
        await uploadToTheEnd(capture)
        XCTAssertEqual(onMain, [true, true, true, true])
    }

    // MARK: What is uploaded

    func testSharePubliclySettingIsPassedThrough() async throws {
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(fake.lastMakePublic, true, "public by default")
        settings.sharePublicly = false
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(fake.lastMakePublic, false)
    }

    /// Screenshots and recordings alike; a choice made meanwhile is for the next.
    func testUploadsGoIntoTheChosenFolder() async throws {
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(fake.lastFile?.folder, "Openshot")
        settings.useDriveFolder("Client work")
        await uploadToTheEnd(try screenshot())
        XCTAssertEqual(fake.lastFile?.folder, "Client work")
        await uploadToTheEnd(try recording(.video))
        XCTAssertEqual(fake.lastFile?.folder, "Client work")
    }

    func testARecordingIsUploadedAsAMovieAndAScreenshotAsAPicture() async throws {
        let movie = try recording(.video)
        await uploadToTheEnd(movie)
        XCTAssertEqual(fake.lastFile?.mimeType, "video/mp4")
        XCTAssertEqual(fake.lastFile?.url, movie.fileURL, "a recording goes up as it is")
        XCTAssertEqual(fake.lastFile?.name, actions.exportName(for: movie))
        XCTAssertEqual(fake.lastFile.map { ($0.name as NSString).pathExtension }, "mp4")

        let picture = try screenshot()
        await uploadToTheEnd(picture)
        XCTAssertEqual(fake.lastFile?.mimeType, "image/png")
        XCTAssertEqual(fake.lastFile?.url, picture.fileURL, "PNG is the session file's own format")

        let gif = try recording(.gif)
        await uploadToTheEnd(gif)
        XCTAssertEqual(fake.lastFile?.mimeType, "image/gif")
    }

    func testTheUploadedNameIsTheSavedFilesName() async throws {
        let capture = try screenshot(saved: "Quarterly report.png")
        await uploadToTheEnd(capture)
        XCTAssertEqual(fake.lastFile?.name, "Quarterly report.png")
        XCTAssertEqual(fake.lastFile?.url, capture.savedURL)
        XCTAssertEqual(fake.lastFile?.mimeType, "image/png")
    }

    func testAnUnsavedCaptureGoesUpUnderTheNameItWouldBeSavedUnder() async throws {
        let capture = try screenshot()
        await uploadToTheEnd(capture)
        XCTAssertEqual(fake.lastFile?.name, actions.suggestedName(for: capture))
        // A saved file that is gone: the session file, under the name it was saved as.
        let moved = try screenshot(saved: "Moved away.png")
        try FileManager.default.removeItem(at: try XCTUnwrap(moved.savedURL))
        await uploadToTheEnd(moved)
        XCTAssertEqual(fake.lastFile?.name, "Moved away.png")
        XCTAssertEqual(fake.lastFile?.url, moved.fileURL)
    }

    func testAnUnsavedScreenshotGoesUpInTheExportFormatFromACopyThatIsRemovedAfterwards() async throws {
        settings.fileFormat = .jpeg
        let capture = try screenshot()
        await uploadToTheEnd(capture)
        let file = try XCTUnwrap(fake.lastFile)
        XCTAssertEqual(file.name, actions.suggestedName(for: capture))
        XCTAssertEqual((file.name as NSString).pathExtension, "jpg")
        XCTAssertEqual(file.mimeType, "image/jpeg")
        XCTAssertNotEqual(file.url, capture.fileURL, "JPEG bytes, not the PNG session file")
        XCTAssertTrue(file.url.path.hasPrefix(store.dragRoot.path + "/"), "made where the launch purge looks")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.deletingLastPathComponent().path),
                       "its folder is removed with it")
        XCTAssertEqual(fake.fileWasThere, [true, true], "there for the whole upload")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path), "removed once the upload ended")
        XCTAssertTrue(FileManager.default.fileExists(atPath: capture.fileURL.path), "the session file stays")

        // Removed when it ends by a cancel too, once the destination's call has returned.
        fake.finish.close()
        let other = try screenshot()
        coordinator.upload(other)
        await untilHeld(fake)
        let copy = try XCTUnwrap(fake.lastFile?.url)
        coordinator.cancel(id: other.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path), "still being read")
        fake.finish.open()
        await coordinator.settled()
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertNotEqual(copy.deletingLastPathComponent(), file.url.deletingLastPathComponent(), "a folder per upload")
    }

    func testAGifStillBeingMadeIsNotUploaded() async throws {
        let movie = try recording(.video)
        gifsBeingMade = [movie.id]
        await uploadToTheEnd(movie)
        XCTAssertEqual(fake.readinessCount, 0)
        XCTAssertEqual(fake.uploadCount, 0)
        XCTAssertEqual(statuses, [])
        XCTAssertFalse(coordinator.isUploading(movie.id))
        gifsBeingMade = []
        await uploadToTheEnd(movie)
        XCTAssertEqual(fake.uploadCount, 1, "once it is made")
    }

    func testNothingIsAskedOfADestinationUntilSomeoneUploads() {
        XCTAssertEqual([fake.readinessCount, fake.uploadCount], [0, 0])
    }
}
