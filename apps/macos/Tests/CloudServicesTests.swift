import Darwin
import XCTest
@testable import NotBoringScreenshot

/// A `SecretStore` kept in memory.
final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]

    func get(key: String) -> String? { lock.withLock { values[key] } }
    func set(key: String, value: String) throws { lock.withLock { values[key] = value } }
    func delete(key: String) throws { _ = lock.withLock { values.removeValue(forKey: key) } }
}

/// A store in memory that counts its reads and, while closed, holds each one
/// until it is opened (at most 10 s, so a mistake fails instead of hanging).
/// A read on the main thread is never held: it is counted as one on the
/// caller's thread, and so is a read on any thread but a service's queue or a
/// `BlockingCall` thread.
final class GatedSecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private var closed = false
    private let gate = DispatchGroup()
    private var counts = (reads: 0, onCallersThread: 0, heldTooLong: 0)
    private var heldHook: (@Sendable () -> Void)?
    /// Called on the reading thread just before a read is held.
    var onHeld: (@Sendable () -> Void)? {
        get { lock.withLock { heldHook } }
        set { lock.withLock { heldHook = newValue } }
    }

    var reads: Int { lock.withLock { counts.reads } }
    var readsOnTheCallersThread: Int { lock.withLock { counts.onCallersThread } }
    var readsHeldTooLong: Int { lock.withLock { counts.heldTooLong } }

    func close() {
        lock.withLock {
            guard !closed else { return }
            closed = true
            gate.enter()
        }
    }

    func open() {
        lock.withLock {
            guard closed else { return }
            closed = false
            gate.leave()
        }
    }

    func get(key: String) -> String? {
        let onMain = Thread.isMainThread
        let expected = !onMain && Self.isAServiceThread()
        let (hold, hook) = lock.withLock { () -> (Bool, (@Sendable () -> Void)?) in
            counts.reads += 1
            if !expected { counts.onCallersThread += 1 }
            return (closed && !onMain, heldHook)
        }
        if hold {
            hook?()
            if gate.wait(timeout: .now() + 10) == .timedOut {
                lock.withLock { counts.heldTooLong += 1 }
            }
        }
        return lock.withLock { values[key] }
    }

    func set(key: String, value: String) throws { lock.withLock { values[key] = value } }
    func delete(key: String) throws { _ = lock.withLock { values.removeValue(forKey: key) } }

    private static func isAServiceThread() -> Bool {
        if Thread.current.name == BlockingCall.threadName { return true }
        let label = String(cString: __dispatch_queue_get_label(nil))
        return label.hasPrefix(LazyClient<Int, NSObject>.labelPrefix)
    }
}

/// Stands in for the browser.
@MainActor
final class FakeBrowser {
    private(set) var opened: [URL] = []
    var answer = true
    var onOpen: (() -> Void)?

    func open(_ url: URL) -> Bool {
        opened.append(url)
        onOpen?()
        return answer
    }
}

/// How the two upload services are set up, when they are ready, and that they
/// never wait for the Keychain on the caller's thread. Nothing here reaches
/// the network: the protocols are tested in the core.
@MainActor
final class CloudServicesTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var secrets: MemorySecretStore!
    private var tmp: URL!
    private let file = UploadFile(url: URL(fileURLWithPath: "/nonexistent/capture.png"), name: "capture.png", mimeType: "image/png")
    private let clientID = "client.apps.example"
    /// Google's sign-in page is never visited here: the browser is a stand-in.
    /// Everything else points at a port on this Mac that nothing listens on.
    private let endpoints = Endpoints(auth: "https://accounts.example.invalid/auth", token: "http://127.0.0.1:9/token",
                                      revoke: "http://127.0.0.1:9/revoke", api: "http://127.0.0.1:9/drive/v3",
                                      upload: "http://127.0.0.1:9/upload/drive/v3")

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "CloudServicesTests.\(UUID().uuidString)"
        // The test bundle carries no Google client ID, whatever the app was built with.
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!, bundle: Bundle(for: Self.self))
        secrets = MemorySecretStore()
        tmp = try makeTempFolder("CloudServicesTests")
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
        try await super.tearDown()
    }

    /// What the core stores for a connection: the token and the address it was issued for.
    private func connection(for origin: String) -> String {
        #"{"origin":"\#(origin)","token":"t0ken"}"#
    }

    /// What the core stores for a Google sign-in: the refresh token and the client ID it was issued for.
    private func googleSignIn(for clientID: String) -> String {
        #"{"client_id":"\#(clientID)","refresh_token":"r"}"#
    }

    private func makeDrive(_ secrets: SecretStore? = nil, browser: FakeBrowser? = nil) -> DriveService {
        let browser = browser ?? FakeBrowser()
        return DriveService(settings: settings, secrets: secrets ?? self.secrets, endpoints: endpoints, openURL: { browser.open($0) })
    }

    /// A file with something in it.
    private func capture() throws -> UploadFile {
        let url = tmp.appendingPathComponent("capture.png")
        try Data(repeating: 7, count: 1000).write(to: url)
        return UploadFile(url: url, name: "capture.png", mimeType: "image/png")
    }

    private func assertThrows<T>(_ expected: CloudError, _ message: String = "", file: StaticString = #filePath, line: UInt = #line,
                                 _ work: () async throws -> T) async {
        do {
            _ = try await work()
            XCTFail("no error \(message)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? CloudError, expected, message, file: file, line: line)
        }
    }

    private func assertUploadIsNotConfigured(_ destination: UploadDestination, _ message: String = "",
                                             file: StaticString = #filePath, line: UInt = #line) async {
        await assertThrows(.NotConfigured, message, file: file, line: line) {
            try await destination.upload(self.file, makePublic: true, progress: { _ in }, cancel: CancelToken())
        }
    }

    // MARK: Google Drive

    func testDriveIsNotConfiguredWithoutAClientID() async throws {
        let drive = makeDrive()
        XCTAssertEqual(drive.kind, .googleDrive)
        var configured = await drive.isConfigured()
        var ready = await drive.isReady()
        XCTAssertFalse(configured); XCTAssertFalse(ready)
        try secrets.set(key: "google.refresh_token", value: googleSignIn(for: ""))
        ready = await drive.isReady()
        XCTAssertFalse(ready)
        await assertUploadIsNotConfigured(drive)
        await assertThrows(.NotConfigured) { try await drive.connect() }
        await assertThrows(.NotConfigured) { try await drive.disconnect() }
        let account = await drive.account()
        XCTAssertNil(account)
        // Spaces alone are no client ID.
        settings.googleClientID = "   "
        drive.reloadConfiguration()
        configured = await drive.isConfigured()
        XCTAssertFalse(configured)
    }

    func testDriveIsReadyOnlyWithAClientIDAndASignInForThatClientID() async throws {
        settings.googleClientID = clientID
        let drive = makeDrive()
        var configured = await drive.isConfigured()
        var ready = await drive.isReady()
        XCTAssertTrue(configured); XCTAssertFalse(ready)
        try secrets.set(key: "google.refresh_token", value: googleSignIn(for: clientID))
        ready = await drive.isReady()
        XCTAssertTrue(ready)
        try secrets.set(key: "google.refresh_token", value: "r")
        ready = await drive.isReady()
        XCTAssertFalse(ready, "a plain token from an earlier version does not count")
        try secrets.set(key: "google.refresh_token", value: googleSignIn(for: "other.apps.example"))
        ready = await drive.isReady()
        XCTAssertFalse(ready, "a sign-in for another client ID does not count")
        try secrets.delete(key: "google.refresh_token")
        ready = await drive.isReady()
        configured = await drive.isConfigured()
        XCTAssertFalse(ready); XCTAssertTrue(configured)
    }

    func testReloadConfigurationPicksUpANewClientID() async throws {
        try secrets.set(key: "google.refresh_token", value: googleSignIn(for: clientID))
        let drive = makeDrive()
        settings.googleClientID = clientID
        var configured = await drive.isConfigured()
        XCTAssertFalse(configured, "only a reload reads the settings again")
        drive.reloadConfiguration()
        configured = await drive.isConfigured()
        var ready = await drive.isReady()
        XCTAssertTrue(configured); XCTAssertTrue(ready)
        // The stored sign-in belongs to the old client ID.
        settings.googleClientID = "other.apps.example"
        drive.reloadConfiguration()
        configured = await drive.isConfigured()
        ready = await drive.isReady()
        XCTAssertTrue(configured); XCTAssertFalse(ready)
        settings.googleClientID = ""
        drive.reloadConfiguration()
        configured = await drive.isConfigured()
        ready = await drive.isReady()
        XCTAssertFalse(configured); XCTAssertFalse(ready)
    }

    func testCancelConnectWithoutASignInIsHarmless() async {
        let unconfigured = makeDrive()
        unconfigured.cancelConnect()
        await unconfigured.settled()
        settings.googleClientID = clientID
        let drive = makeDrive()
        drive.cancelConnect()
        _ = await drive.isConfigured()
        drive.cancelConnect()
        drive.cancelConnect()
        await drive.settled()
        let configured = await drive.isConfigured()
        let ready = await drive.isReady()
        XCTAssertTrue(configured); XCTAssertFalse(ready)
    }

    func testDriveReadsNothingUntilItIsFirstNeeded() async {
        settings.googleClientID = clientID
        let store = GatedSecretStore()
        let drive = makeDrive(store)
        await drive.settled()
        XCTAssertEqual(store.reads, 0, "init read the store")
        drive.reloadConfiguration()
        drive.reloadConfiguration()
        await drive.settled()
        XCTAssertEqual(store.reads, 0, "a reload read the store")
        let configured = await drive.isConfigured()
        XCTAssertTrue(configured)
        XCTAssertGreaterThan(store.reads, 0, "building the client reads the client secret")
        XCTAssertEqual(store.readsOnTheCallersThread, 0)
    }

    /// As the app makes it at launch, on the main thread, without endpoints:
    /// no client is built there, so nothing is asked of the core. Google's own
    /// endpoints are asked for when the client is first needed, on the
    /// service's queue: the sign-in then goes to Google's page.
    func testDriveWithoutEndpointsAsksTheCoreForGooglesOnlyWhenItBuildsItsClient() async throws {
        settings.googleClientID = clientID
        let store = GatedSecretStore()
        let browser = FakeBrowser()
        browser.answer = false
        let drive = DriveService(settings: settings, secrets: store, openURL: { browser.open($0) })
        await drive.settled()
        XCTAssertEqual(store.reads, 0, "init built a client")
        await assertThrows(.Io("the browser could not be opened")) { try await drive.connect() }
        XCTAssertGreaterThan(store.reads, 0, "the client was built for the sign-in")
        XCTAssertEqual(store.readsOnTheCallersThread, 0)
        XCTAssertEqual(try XCTUnwrap(browser.opened.first).host, "accounts.google.com")
    }

    func testDriveNeverWaitsForTheStoreOnTheCallersThread() async throws {
        settings.googleClientID = clientID
        let store = GatedSecretStore()
        try store.set(key: "google.refresh_token", value: googleSignIn(for: clientID))
        let held = expectation(description: "a read is held")
        held.assertForOverFulfill = false
        store.onHeld = { held.fulfill() }
        store.close()
        addTeardownBlock { store.open() }

        let drive = makeDrive(store)
        let first = Task { await drive.isReady() }
        await fulfillment(of: [held], timeout: 10)
        // While that read is held, none of these waits for it.
        drive.reloadConfiguration()
        let other = makeDrive(store)
        other.reloadConfiguration()
        drive.cancelConnect()
        let second = Task { await drive.isReady() }
        XCTAssertEqual(store.readsOnTheCallersThread, 0)

        store.open()
        let firstAnswer = await first.value
        let secondAnswer = await second.value
        XCTAssertTrue(firstAnswer); XCTAssertTrue(secondAnswer)
        XCTAssertEqual(store.readsOnTheCallersThread, 0)
        XCTAssertEqual(store.readsHeldTooLong, 0)
    }

    func testCancellingTheTaskEndsAWaitingSignIn() async throws {
        settings.googleClientID = clientID
        let browser = FakeBrowser()
        let opened = expectation(description: "the browser is sent to the sign-in page")
        browser.onOpen = { opened.fulfill() }
        let drive = makeDrive(browser: browser)
        let signIn = Task { try await drive.connect() }
        await fulfillment(of: [opened], timeout: 10)
        let port = try XCTUnwrap(redirectPort(browser.opened.first))
        signIn.cancel()
        await assertThrows(.Cancelled) { try await signIn.value }
        XCTAssertFalse(acceptsConnections(port: port), "the sign-in listener is still open")
    }

    func testABrowserThatDoesNotOpenEndsTheSignIn() async throws {
        settings.googleClientID = clientID
        let browser = FakeBrowser()
        var listening = false
        browser.onOpen = { listening = self.redirectPort(browser.opened.last).map(acceptsConnections(port:)) ?? false }
        browser.answer = false
        let drive = makeDrive(browser: browser)
        await assertThrows(.Io("the browser could not be opened")) { try await drive.connect() }
        XCTAssertTrue(listening, "the sign-in was waiting while the browser was asked")
        await drive.settled()
        let port = try XCTUnwrap(redirectPort(browser.opened.first))
        XCTAssertFalse(acceptsConnections(port: port), "the sign-in listener is still open")
    }

    func testOnlyAnHTTPSAddressOrOneOnThisMacGoesToTheBrowser() async throws {
        settings.googleClientID = clientID
        let refused = ["ftp://accounts.example.invalid/auth", "http://accounts.example.invalid/auth", "file:///tmp/auth"]
        for auth in refused {
            let browser = FakeBrowser()
            let drive = DriveService(settings: settings, secrets: secrets,
                                     endpoints: Endpoints(auth: auth, token: endpoints.token, revoke: endpoints.revoke,
                                                          api: endpoints.api, upload: endpoints.upload),
                                     openURL: { browser.open($0) })
            await assertThrows(.NotConfigured, auth) { try await drive.connect() }
            XCTAssertTrue(browser.opened.isEmpty, auth)
        }
        for auth in ["http://127.0.0.1:9/auth", "http://localhost:9/auth", "https://accounts.example.invalid/auth"] {
            let browser = FakeBrowser()
            browser.answer = false
            let drive = DriveService(settings: settings, secrets: secrets,
                                     endpoints: Endpoints(auth: auth, token: endpoints.token, revoke: endpoints.revoke,
                                                          api: endpoints.api, upload: endpoints.upload),
                                     openURL: { browser.open($0) })
            await assertThrows(.Io("the browser could not be opened"), auth) { try await drive.connect() }
            XCTAssertEqual(browser.opened.count, 1, auth)
        }
    }

    func testCancellingTheTaskRaisesTheUploadsCancelToken() async throws {
        settings.googleClientID = clientID
        let store = GatedSecretStore()
        try store.set(key: "google.refresh_token", value: googleSignIn(for: clientID))
        let drive = makeDrive(store)
        _ = await drive.isConfigured()
        try await assertCancellingRaisesTheToken(drive, store)
    }

    func testAReleasedServiceIsFreed() async {
        settings.googleClientID = clientID
        weak var released: DriveService?
        do {
            let drive = makeDrive()
            _ = await drive.isConfigured()
            drive.cancelConnect()
            await drive.settled()
            released = drive
        }
        XCTAssertNil(released)
    }

    func testDriveConfigNeverShowsItsSecret() {
        let config = DriveConfig(clientId: clientID, clientSecret: "s3cret-value", endpoints: endpoints)
        var dumped = ""
        dump(config, to: &dumped)
        for shown in [String(describing: config), String(reflecting: config), "\(config)", dumped,
                      String(describing: [config]), String(describing: Optional(config))] {
            XCTAssertFalse(shown.contains("s3cret-value"), shown)
            XCTAssertTrue(shown.contains(clientID), shown)
        }
    }

    // MARK: Not Boring Cloud

    func testCloudIsNotConfiguredForAnUnusableAddress() async throws {
        try secrets.set(key: "cloud.token", value: connection(for: "http://example.com"))
        for address in ["", "http://example.com", "ftp://x"] {
            settings.cloudServerURL = address
            let cloud = CloudService(settings: settings, secrets: secrets)
            XCTAssertEqual(cloud.kind, .notBoringCloud)
            let configured = await cloud.isConfigured()
            let ready = await cloud.isReady()
            XCTAssertFalse(configured, address); XCTAssertFalse(ready, address)
            await assertUploadIsNotConfigured(cloud, address)
            await assertThrows(.NotConfigured, address) { try await cloud.connect(token: "t0ken") }
            let instance = await cloud.instance()
            XCTAssertNil(instance, address)
        }
    }

    func testCloudIsReadyOnlyWithAUsableAddressAndATokenStoredForThatAddress() async throws {
        settings.cloudServerURL = "https://cloud.example.com"
        let cloud = CloudService(settings: settings, secrets: secrets)
        var configured = await cloud.isConfigured()
        var ready = await cloud.isReady()
        XCTAssertTrue(configured); XCTAssertFalse(ready)
        try secrets.set(key: "cloud.token", value: connection(for: "https://other.example.com"))
        ready = await cloud.isReady()
        XCTAssertFalse(ready, "a token for another address does not count")
        try secrets.set(key: "cloud.token", value: connection(for: "https://cloud.example.com"))
        ready = await cloud.isReady()
        XCTAssertTrue(ready)
        settings.cloudServerURL = "https://other.example.com"
        cloud.reloadConfiguration()
        configured = await cloud.isConfigured()
        ready = await cloud.isReady()
        XCTAssertTrue(configured); XCTAssertFalse(ready)
    }

    func testCloudReadsNothingUntilItIsFirstNeeded() async {
        settings.cloudServerURL = "https://cloud.example.com"
        let store = GatedSecretStore()
        let cloud = CloudService(settings: settings, secrets: store)
        cloud.reloadConfiguration()
        _ = await cloud.isConfigured()
        XCTAssertEqual(store.reads, 0, "setting up or building the client read the store")
        let ready = await cloud.isReady()
        XCTAssertFalse(ready)
        XCTAssertEqual(store.reads, 1)
        XCTAssertEqual(store.readsOnTheCallersThread, 0)
    }

    func testCloudNeverWaitsForTheStoreOnTheCallersThread() async throws {
        settings.cloudServerURL = "https://cloud.example.com"
        let store = GatedSecretStore()
        try store.set(key: "cloud.token", value: connection(for: "https://cloud.example.com"))
        let held = expectation(description: "a read is held")
        held.assertForOverFulfill = false
        store.onHeld = { held.fulfill() }
        store.close()
        addTeardownBlock { store.open() }

        let cloud = CloudService(settings: settings, secrets: store)
        let first = Task { await cloud.isReady() }
        await fulfillment(of: [held], timeout: 10)
        cloud.reloadConfiguration()
        CloudService(settings: settings, secrets: store).reloadConfiguration()
        let second = Task { await cloud.isReady() }
        XCTAssertEqual(store.readsOnTheCallersThread, 0)

        store.open()
        let firstAnswer = await first.value
        let secondAnswer = await second.value
        XCTAssertTrue(firstAnswer); XCTAssertTrue(secondAnswer)
        XCTAssertEqual(store.readsOnTheCallersThread, 0)
        XCTAssertEqual(store.readsHeldTooLong, 0)
    }

    func testCancellingTheTaskRaisesTheCloudUploadsCancelToken() async throws {
        settings.cloudServerURL = "http://127.0.0.1:9"
        let store = GatedSecretStore()
        try store.set(key: "cloud.token", value: connection(for: "http://127.0.0.1:9"))
        try await assertCancellingRaisesTheToken(CloudService(settings: settings, secrets: store), store)
    }

    /// A store whose every write fails with `error`.
    private final class FailingSecretStore: SecretStore, @unchecked Sendable {
        private let error: Error
        init(_ error: Error) { self.error = error }
        func get(key: String) -> String? { nil }
        func set(key: String, value: String) throws { throw error }
        func delete(key: String) throws { throw error }
    }

    private struct OtherError: Error {}

    func testAStoreFailureReachesTheCallerAsAStoreError() async {
        settings.cloudServerURL = "https://cloud.example.com"
        // Disconnecting only deletes from the store, so nothing is sent.
        let failures: [(Error, String)] = [
            (SecretStoreError.Failed(message: "keychain status -25308"), "keychain status -25308"),
            // Any other error crosses as its description, instead of stopping the app.
            (OtherError(), String(describing: OtherError())),
        ]
        for (thrown, message) in failures {
            let cloud = CloudService(settings: settings, secrets: FailingSecretStore(thrown))
            await assertThrows(.Store(message)) { try await cloud.disconnect() }
        }
    }

    // MARK: Blocking calls

    func testBlockingCallRunsOnAThreadOfItsOwn() async throws {
        let (onMain, name) = try await BlockingCall.run { (Thread.isMainThread, Thread.current.name) }
        XCTAssertFalse(onMain)
        XCTAssertEqual(name, BlockingCall.threadName)
        await assertThrows(.Cancelled) { try await BlockingCall.run { () throws -> Int in throw CloudError.Cancelled } }
    }

    func testACancelledBlockingCallStillAnswersWithWhatTheWorkReturns() async throws {
        let started = expectation(description: "the work runs")
        let release = DispatchSemaphore(value: 0)
        let call = Task { try await BlockingCall.run { () -> Int in
            started.fulfill()
            _ = release.wait(timeout: .now() + 10)
            return 7
        } }
        await fulfillment(of: [started], timeout: 10)
        call.cancel()
        release.signal()
        let value = try await call.value
        XCTAssertEqual(value, 7)
    }

    // MARK: Helpers

    /// Holds the upload in its first read of the store, cancels the task, and
    /// expects the token raised and the upload ended before anything is sent.
    private func assertCancellingRaisesTheToken(_ destination: UploadDestination, _ store: GatedSecretStore,
                                                file: StaticString = #filePath, line: UInt = #line) async throws {
        let capture = try capture()
        let held = expectation(description: "the upload reads the store")
        held.assertForOverFulfill = false
        store.onHeld = { held.fulfill() }
        store.close()
        addTeardownBlock { store.open() }
        let token = CancelToken()
        let upload = Task { try await destination.upload(capture, makePublic: true, progress: { _ in }, cancel: token) }
        await fulfillment(of: [held], timeout: 10)
        upload.cancel()
        // The token is raised on another thread: wait for it, at most 10 s.
        let deadline = Date().addingTimeInterval(10)
        while !token.isCancelled(), Date() < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(token.isCancelled(), file: file, line: line)
        store.open()
        await assertThrows(.Cancelled, file: file, line: line) { try await upload.value }
        XCTAssertEqual(store.readsOnTheCallersThread, 0, file: file, line: line)
    }

    /// The loopback port a sign-in URL sends the browser back to.
    private func redirectPort(_ url: URL?) -> UInt16? {
        guard let url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let redirect = items.first(where: { $0.name == "redirect_uri" })?.value,
              let port = URL(string: redirect)?.port else { return nil }
        return UInt16(exactly: port)
    }
}

/// True when something on this Mac accepts a connection on `port`.
private func acceptsConnections(port: UInt16) -> Bool {
    let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
    guard socket >= 0 else { return false }
    defer { close(socket) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            Darwin.connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
        }
    }
}
