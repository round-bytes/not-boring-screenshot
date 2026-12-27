import AppKit
import XCTest
@testable import NotBoringScreenshot

/// The app with everything around it made up: what it records, where it
/// saves, its history and the making of GIFs.
@MainActor
class InAppRecordingCase: XCTestCase {
    var tmp: URL!
    var folder: URL!
    var pasteboard: NSPasteboard!
    var suiteName: String!
    var settings: AppSettings!
    var env: AppEnvironment!
    var encoder: FakeGIFEncoder!
    var session: RecordingSession!
    var maker: FakeSourceMaker!
    var clock: TestClock!
    var scheduler: FakeScheduler!
    var errors: FakeErrors!
    let target = RecordingTarget.area(rect: CGRect(x: 10, y: 20, width: 160, height: 90), displayID: 7)
    /// Where uploads go: a case that hands some in has uploads on.
    var uploadDestinations: UploadDestinations? { nil }

    override func setUp() async throws {
        tmp = try makeTempFolder("InAppRecording")
        folder = tmp.appendingPathComponent("Saved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suiteName = "InAppRecording.\(UUID().uuidString)"
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!)
        settings.saveFolder = folder
        pasteboard = makeTestPasteboard()
        env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: uploadDestinations != nil,
                             uploadDestinations: uploadDestinations, inputs: .fake(), historyRoot: tmp.appendingPathComponent("History"),
                             captureRoot: tmp.appendingPathComponent("Captures"))
        env.pasteboard = pasteboard
        errors = FakeErrors()
        env.errors = errors
        encoder = FakeGIFEncoder(); maker = FakeSourceMaker(); clock = TestClock(); scheduler = FakeScheduler()
        env.gifs.encode = { [encoder] in try await encoder!.encode($0, $1, $2, $3) }
        env.quickAccess.schedule = { [scheduler] in scheduler!.schedule($0, $1) }
        session = RecordingSession(store: env.store, sources: maker, microphones: FakeMicrophones(), watch: FakeRecordingWatch(), ticker: FakeTicker(),
                                   now: { [clock] in clock!.now })
        env.recorder = session
    }

    override func tearDown() async throws {
        env.quickAccess.closeAll()
        env.trims.forEach { $0.discard() }
        await encoder.completeAll()
        await env.gifs.finish()
        await session.discard()
        env = nil; session = nil
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
    }

    /// Records; a GIF up to where it is being made.
    func record(_ media: MediaType = .gif, seconds: Double = 1) async throws -> UUID {
        try await film(media, seconds: seconds)
        return try XCTUnwrap(env.history.entries.first?.id)
    }

    /// The same, for when the history does not have it.
    func film(_ media: MediaType, seconds: Double = 1) async throws {
        let before = encoder.requests.count
        await session.start(target, RecordingOptions(fps: 15), as: media)
        let picture = try TestMedia.pixelBuffer(width: 320, height: 180, tone: .warm)
        for _ in 0..<Int((min(seconds, 1) * 10).rounded()) {
            maker.sources.last?.onVideo?(try TestMedia.frame(picture, at: clock.now))
            clock.advance(0.1)
        }
        clock.advance(max(seconds - 1, 0))
        await session.stop()
        if media == .gif && before == 0 { await encoder.untilAsked(1) }
    }

    func card(_ id: UUID) throws -> ThumbnailView { try XCTUnwrap(env.quickAccess.panels[id]?.thumbnail) }
    func made(_ id: UUID) async { await encoder.completeAll(); await env.gifs.finish() }
    /// What was saved, by extension.
    var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { ($0 as NSString).pathExtension }.sorted() }
    var sessionFiles: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: env.store.root.path)) ?? []).sorted() }
    var historyFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: tmp.appendingPathComponent("History").path)) ?? []).filter { $0.hasPrefix("index") == false }.sorted()
    }
}
