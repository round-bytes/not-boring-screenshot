import XCTest
@testable import NotBoringScreenshot

/// Holds a fake's call until `release()`, to see the tab while it waits.
final class FakeCallHold: @unchecked Sendable {
    private let lock = NSLock()
    private var released = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Called once a call waits here.
    var onHeld: (@Sendable () -> Void)?

    func wait() async {
        await withCheckedContinuation { continuation in
            let held = lock.withLock { () -> Bool in
                if released { return false }
                waiting.append(continuation)
                return true
            }
            if held { onHeld?() } else { continuation.resume() }
        }
    }

    func release() {
        let all = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            released = true
            defer { waiting = [] }
            return waiting
        }
        all.forEach { $0.resume() }
    }
}

/// Builds a bundle whose Info.plist holds `info`, as a build's would, in a
/// folder of its own under `folder`.
func makeInfoBundle(_ info: [String: String], in folder: URL) throws -> Bundle {
    let contents = folder.appendingPathComponent("\(UUID().uuidString).bundle/Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    let plist = try PropertyListSerialization.data(fromPropertyList: info.merging(["CFBundleIdentifier": "tests.cloud"]) { a, _ in a },
                                                  format: .xml, options: 0)
    try plist.write(to: contents.appendingPathComponent("Info.plist"))
    return try XCTUnwrap(Bundle(url: contents.deletingLastPathComponent()))
}

/// A Google Drive service that answers what the test sets. A `connect()`
/// with no queued result waits until `cancelConnect()`; one made while
/// another waits fails at once, so that a test sees it instead of hanging.
final class FakeDriveAccount: DriveConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var state = (configured: true, ready: false, calls: [String](), results: [Result<Account, CloudError>]())
    private let account = Account(email: "a@example.com", displayName: "A")
    private var waiting: CheckedContinuation<Account, Error>?
    private var holds: (ready: FakeCallHold?, account: FakeCallHold?) = (nil, nil)
    private var failure: (error: CloudError?, forgets: Bool) = (nil, true)
    private var asked = 0
    /// Called once a `connect()` waits for `cancelConnect()`.
    var onWaiting: (@Sendable () -> Void)?
    /// Called on the main actor as `disconnect()` begins.
    var onDisconnect: (@MainActor () -> Void)?
    /// Holds `disconnect()` until released.
    var disconnectHold: FakeCallHold?
    /// Called inside `reloadConfiguration()`.
    var onReload: (@MainActor () -> Void)?
    /// Called as `isConfigured()` is asked, which a refresh does first.
    var onRefresh: (@Sendable () -> Void)?

    /// Holds the next `isReady()` until released; it then answers what was
    /// true when it was asked.
    func holdNextReady(_ hold: FakeCallHold) { lock.withLock { holds.ready = hold } }

    /// Holds the next `account()` until released.
    func holdNextAccount(_ hold: FakeCallHold) { lock.withLock { holds.account = hold } }

    /// `disconnect()` throws `error`; `forgets` says whether the sign-in is
    /// gone from this Mac all the same, as the service forgets it first.
    func failDisconnect(_ error: CloudError, forgets: Bool) { lock.withLock { failure = (error, forgets) } }

    /// How many times `isConfigured()` was asked.
    var refreshes: Int { lock.withLock { asked } }

    var configured: Bool {
        get { lock.withLock { state.configured } }
        set { lock.withLock { state.configured = newValue } }
    }

    var ready: Bool {
        get { lock.withLock { state.ready } }
        set { lock.withLock { state.ready = newValue } }
    }

    private var answersAccount = true

    /// `account()` answers nil, as it does offline.
    func goOffline() { lock.withLock { answersAccount = false } }

    /// Every call that does something, in order: connect, cancelConnect, disconnect, reload.
    var calls: [String] { lock.withLock { state.calls } }

    func queue(_ result: Result<Account, CloudError>) { lock.withLock { state.results.append(result) } }

    private func record(_ call: String) { lock.withLock { state.calls.append(call) } }

    func isConfigured() async -> Bool {
        lock.withLock { asked += 1 }
        onRefresh?()
        return configured
    }

    func isReady() async -> Bool {
        let answer = ready
        let hold = lock.withLock { () -> FakeCallHold? in
            defer { holds.ready = nil }
            return holds.ready
        }
        await hold?.wait()
        return answer
    }

    func connect() async throws -> Account {
        record("connect")
        let next = lock.withLock { state.results.isEmpty ? nil : state.results.removeFirst() }
        if let next {
            let account = try next.get()
            ready = true
            return account
        }
        return try await withCheckedThrowingContinuation { continuation in
            let second = lock.withLock { () -> Bool in
                if waiting != nil { return true }
                waiting = continuation
                return false
            }
            if second {
                continuation.resume(throwing: CloudError.StateMismatch)
            } else {
                onWaiting?()
            }
        }
    }

    func cancelConnect() {
        record("cancelConnect")
        let continuation = lock.withLock { () -> CheckedContinuation<Account, Error>? in
            defer { waiting = nil }
            return waiting
        }
        continuation?.resume(throwing: CloudError.Cancelled)
    }

    func disconnect() async throws {
        if let onDisconnect { await MainActor.run { onDisconnect() } }
        await disconnectHold?.wait()
        record("disconnect")
        let failure = lock.withLock { self.failure }
        if let error = failure.error {
            if failure.forgets { ready = false }
            throw error
        }
        ready = false
    }

    func account() async -> Account? {
        let hold = lock.withLock { () -> FakeCallHold? in
            defer { holds.account = nil }
            return holds.account
        }
        await hold?.wait()
        return lock.withLock { answersAccount ? account : nil }
    }

    @MainActor func reloadConfiguration() {
        record("reload")
        onReload?()
    }
}

/// A `SecretStore` in memory that counts its calls, and those made on the
/// main thread.
final class CountingSecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    private var counts = (all: 0, onMain: 0)
    /// Writes throw, as a Keychain that refuses access does.
    var refusesWrites = false

    var calls: Int { lock.withLock { counts.all } }
    var callsOnTheMainThread: Int { lock.withLock { counts.onMain } }

    /// Read without counting.
    func peek(_ key: String) -> String? { lock.withLock { values[key] } }

    /// Written without counting.
    func plant(_ key: String, _ value: String) { lock.withLock { values[key] = value } }

    private func count() {
        let onMain = Thread.isMainThread
        lock.withLock {
            counts.all += 1
            if onMain { counts.onMain += 1 }
        }
    }

    func get(key: String) -> String? {
        count()
        return lock.withLock { values[key] }
    }

    func set(key: String, value: String) throws {
        count()
        if lock.withLock({ refusesWrites }) { throw SecretStoreError.Failed(message: "keychain status -25293") }
        lock.withLock { values[key] = value }
    }

    func delete(key: String) throws {
        count()
        _ = lock.withLock { values.removeValue(forKey: key) }
    }
}

@MainActor
final class CloudSettingsModelTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var drive: FakeDriveAccount!
    private var secrets: CountingSecretStore!
    private var model: CloudSettingsModel!
    /// What the model asked VoiceOver to say, in order.
    private var said: [String] = []
    /// The bundle standing for the app's: the test bundle carries no client
    /// ID or secret, whatever this machine's build supplies.
    private var bundle: Bundle!
    private var folder: URL!

    private static let clientID = "abc.apps.googleusercontent.com"

    override func setUp() async throws {
        suiteName = "CloudSettingsModelTests.\(UUID().uuidString)"
        bundle = Bundle(for: Self.self)
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)), bundle: bundle)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CloudSettingsModelTests-\(UUID().uuidString)")
        drive = FakeDriveAccount()
        secrets = CountingSecretStore()
        // A client secret is in the Keychain unless a test takes it away.
        secrets.plant(GoogleCredentials.secretKey, "s0")
        said = []
        model = makeModel()
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeModel() -> CloudSettingsModel {
        let model = CloudSettingsModel(drive: drive, settings: settings, secrets: secrets, bundle: bundle)
        model.announce = { [weak self] text in self?.said.append(text) }
        return model
    }

    /// No client secret anywhere: none in the Keychain, none in the build.
    private func takeTheSecretAway() {
        secrets = CountingSecretStore()
        model = makeModel()
    }

    /// A client ID is set, nobody is signed in, and the model knows it.
    private func startDisconnected() async {
        settings.googleClientID = Self.clientID
        model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .disconnected)
    }

    /// Signed in to Google and to a server, and the model knows it.
    private func startConnected() async {
        settings.googleClientID = Self.clientID
        drive.ready = true
        model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
    }

    /// Runs `work` in a task of its own; the expectation is met when it returns.
    private func start(_ name: String, _ work: @escaping @MainActor () async -> Void) -> XCTestExpectation {
        let returned = expectation(description: "\(name) returned")
        Task {
            await work()
            returned.fulfill()
        }
        return returned
    }

    /// Waits for `started` to return, failing instead of hanging if it never does.
    private func finish(_ started: XCTestExpectation) async {
        await fulfillment(of: [started], timeout: 5)
    }

    /// Starts a sign-in that waits for the browser, and returns once it does.
    private func startConnecting() async -> XCTestExpectation {
        let waiting = expectation(description: "the sign-in waits for the browser")
        drive.onWaiting = { waiting.fulfill() }
        let started = start("connectDrive") { [model] in await model?.connectDrive() }
        await fulfillment(of: [waiting], timeout: 5)
        XCTAssertEqual(model.driveStatus, .connecting)
        return started
    }

    // MARK: Starting

    func testEmptyClientIDIsNotConfigured() {
        XCTAssertEqual(model.driveStatus, .notConfigured)
        XCTAssertFalse(model.canConnectDrive)
    }

    func testStatusesStartAsCheckingAndRefreshSetsThem() async {
        settings.googleClientID = Self.clientID
        drive.ready = true
        model = makeModel()
        XCTAssertEqual(model.driveStatus, .checking)
        XCTAssertEqual(model.driveSentence, CloudSettingsModel.driveIntro, "checking says what the destination is")
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
        XCTAssertEqual(model.driveSentence, "Connected as a@example.com")
    }

    func testRefreshFindsNobodySignedIn() async {
        settings.googleClientID = Self.clientID
        model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertTrue(model.canConnectDrive)
        drive.configured = false
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .notConfigured)
    }

    func testTheInitialiserReadsNoSecret() async {
        settings.googleClientID = Self.clientID
        model = makeModel()
        XCTAssertEqual(secrets.calls, 0)
        await model.refresh()
        XCTAssertGreaterThan(secrets.calls, 0, "refresh learns whether a secret is stored")
        XCTAssertEqual(secrets.callsOnTheMainThread, 0)
    }

    func testConnectedButOfflineStillSaysConnected() async {
        settings.googleClientID = Self.clientID
        drive.ready = true
        drive.goOffline()
        model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .connected(email: nil))
        XCTAssertEqual(model.driveSentence, "Connected")
    }

    // MARK: Google's credentials

    func testAnEmptySecretFieldLeavesTheStoredSecretAlone() async {
        await model.refresh()
        XCTAssertEqual(model.secretSource, .keychain)
        XCTAssertEqual(model.secretPlaceholder, "Saved")
        model.clientID = Self.clientID
        model.clientSecret = ""
        await model.saveCredentials()
        XCTAssertEqual(secrets.peek(GoogleCredentials.secretKey), "s0")
        XCTAssertEqual(model.secretSource, .keychain)
        XCTAssertEqual(model.clientSecret, "", "the field is never filled in from the Keychain")
    }

    func testATypedSecretIsStoredTrimmedAndForgotten() async {
        takeTheSecretAway()
        XCTAssertEqual(model.secretPlaceholder, "Client secret")
        model.clientID = Self.clientID
        model.clientSecret = "  s1 \n"
        await model.saveCredentials()
        XCTAssertEqual(secrets.peek(GoogleCredentials.secretKey), "s1")
        XCTAssertEqual(model.clientSecret, "")
        XCTAssertEqual(model.secretSource, .keychain)
        XCTAssertEqual(model.secretPlaceholder, "Saved")
        XCTAssertEqual(secrets.callsOnTheMainThread, 0)
        XCTAssertNil(model.credentialsMessage)
    }

    func testASecretTheKeychainRefusesChangesNothing() async {
        await startDisconnected()
        secrets.refusesWrites = true
        model.clientID = "new.apps.googleusercontent.com"
        model.clientSecret = "s1"
        await model.saveCredentials()
        XCTAssertEqual(model.clientSecret, "s1", "kept, so Save can be tried again")
        XCTAssertEqual(model.credentialsMessage, "The client secret could not be saved.")
        XCTAssertEqual(settings.googleClientID, Self.clientID, "the new ID never runs with the old secret")
        XCTAssertEqual(drive.calls, [], "nothing is reloaded")
        XCTAssertEqual(secrets.peek(GoogleCredentials.secretKey), "s0")
        XCTAssertEqual(said, ["The client secret could not be saved."])
        secrets.refusesWrites = false
        await model.saveCredentials()
        XCTAssertNil(model.credentialsMessage)
        XCTAssertEqual(model.clientSecret, "")
        XCTAssertEqual(settings.googleClientID, "new.apps.googleusercontent.com")
        XCTAssertEqual(drive.calls, ["reload"])
    }

    func testASecretTheKeychainRefusesWhileConnectedKeepsTheSignIn() async {
        await startConnected()
        secrets.refusesWrites = true
        model.clientSecret = "s1"
        await model.saveCredentials()
        XCTAssertEqual(drive.calls, [], "not disconnected for a change that did not happen")
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
    }

    func testSavingCredentialsTrimsAndMovesToDisconnected() async {
        model.clientID = "  abc.apps.googleusercontent.com \n"
        XCTAssertTrue(model.canSaveCredentials)
        await model.saveCredentials()
        XCTAssertEqual(settings.googleClientID, "abc.apps.googleusercontent.com")
        XCTAssertEqual(model.clientID, "abc.apps.googleusercontent.com")
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertEqual(drive.calls, ["reload"])
        XCTAssertFalse(model.canSaveCredentials, "nothing left to save")
    }

    func testSaveIsOnlyOfferedForAChange() async {
        await startDisconnected()
        XCTAssertFalse(model.canSaveCredentials)
        model.clientID = " \(Self.clientID) "
        XCTAssertFalse(model.canSaveCredentials, "spaces are not a change")
        model.clientSecret = "s1"
        XCTAssertTrue(model.canSaveCredentials)
    }

    func testChangingCredentialsWhileConnectedDisconnectsFirst() async {
        await startConnected()
        var idWhenDisconnecting: String?
        drive.onDisconnect = { [settings] in idWhenDisconnecting = settings?.googleClientID }
        model.clientID = "new.apps.googleusercontent.com"
        await model.saveCredentials()
        XCTAssertEqual(drive.calls, ["disconnect", "reload"])
        XCTAssertEqual(idWhenDisconnecting, Self.clientID, "the old sign-in is revoked with its own client")
        XCTAssertEqual(settings.googleClientID, "new.apps.googleusercontent.com")
        XCTAssertEqual(model.driveStatus, .disconnected)
    }

    func testAChangedSecretAloneWhileConnectedDisconnectsFirst() async {
        await startConnected()
        var idWhenDisconnecting: String?
        drive.onDisconnect = { [settings] in idWhenDisconnecting = settings?.googleClientID }
        model.clientSecret = "s2"
        await model.saveCredentials()
        XCTAssertEqual(drive.calls, ["disconnect", "reload"], "the old sign-in ends before the service takes the new secret")
        XCTAssertEqual(idWhenDisconnecting, Self.clientID)
        XCTAssertEqual(secrets.peek(GoogleCredentials.secretKey), "s2")
        XCTAssertEqual(model.driveStatus, .disconnected)
    }

    // MARK: A client secret

    func testAClientIDWithoutAnySecretIsNotConfigured() async {
        takeTheSecretAway()
        settings.googleClientID = Self.clientID
        model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .notConfigured)
        XCTAssertEqual(model.secretSource, CloudSettingsModel.SecretSource.none)
        XCTAssertEqual(model.driveHint, "Add the client secret under Advanced too.")
        XCTAssertFalse(model.canConnectDrive, "Google would refuse the sign-in at its last step")
        XCTAssertEqual(model.secretPlaceholder, "Client secret")
    }

    func testWithoutAClientIDTheHintAsksForIt() async {
        drive.configured = false
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .notConfigured)
        XCTAssertEqual(model.driveHint, "Add a client ID under Advanced first.")
        takeTheSecretAway()
        await model.refresh()
        XCTAssertEqual(model.driveHint, "Add a client ID under Advanced first.", "the ID comes first")
    }

    func testThePlaceholderSaysWhereTheSecretIs() async throws {
        settings.googleClientID = Self.clientID
        model = makeModel()
        await model.refresh()
        XCTAssertEqual(model.secretPlaceholder, "Saved", "in the Keychain")

        bundle = try makeInfoBundle([GoogleCredentials.bundledSecretKey: " built-secret \n"], in: folder)
        takeTheSecretAway()
        await model.refresh()
        XCTAssertEqual(model.secretSource, .build)
        XCTAssertEqual(model.secretPlaceholder, "Supplied by this build")
        XCTAssertEqual(model.driveStatus, .disconnected, "a build's secret is a secret")
        XCTAssertNil(model.driveHint)
        XCTAssertEqual(model.clientSecret, "", "never filled in")

        bundle = Bundle(for: Self.self)
        takeTheSecretAway()
        await model.refresh()
        XCTAssertEqual(model.secretPlaceholder, "Client secret", "none at all")
        XCTAssertEqual(secrets.callsOnTheMainThread, 0)
    }

    /// A build that carries the ID and its secret: nothing to fill in, and a
    /// secret typed earlier for another client is not used with it.
    func testABuiltInClientNeedsOnlyTheSignIn() async throws {
        bundle = try makeInfoBundle([AppSettings.bundledGoogleClientIDKey: " \(Self.clientID) ",
                                     GoogleCredentials.bundledSecretKey: "built-secret"], in: folder)
        settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName)), bundle: bundle)
        model = makeModel()
        await model.refresh()
        XCTAssertTrue(model.usesBuiltInClient)
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertEqual(model.secretSource, .build)
        XCTAssertNil(model.driveHint)
        XCTAssertTrue(model.canConnectDrive)
        let stored = MemorySecretStore()
        try stored.set(key: GoogleCredentials.secretKey, value: "typed-secret")
        XCTAssertEqual(GoogleCredentials.clientSecret(for: Self.clientID, secrets: stored, bundle: bundle), "built-secret")
        XCTAssertEqual(GoogleCredentials.clientSecret(for: "own.apps.example", secrets: stored, bundle: bundle), "typed-secret")

        drive.queue(.failure(.ClientRejected))
        await model.connectDrive()
        XCTAssertEqual(model.driveError, "Google did not accept this version of the app. Update the app, then try again.")
        XCTAssertFalse(model.showsAdvanced)

        settings.googleClientID = "own.apps.example"
        XCTAssertFalse(model.usesBuiltInClient, "an ID of one's own keeps its fields")
    }

    func testABuildWithoutItsSecretIsNotBuiltIn() throws {
        let half = try makeInfoBundle([AppSettings.bundledGoogleClientIDKey: Self.clientID], in: folder)
        XCTAssertFalse(GoogleCredentials.isBuiltIn(Self.clientID, bundle: half))
        XCTAssertFalse(GoogleCredentials.isBuiltIn("", bundle: bundle))
    }

    func testSavingASecretMakesConnectAvailable() async {
        takeTheSecretAway()
        settings.googleClientID = Self.clientID
        model = makeModel()
        await model.refresh()
        XCTAssertFalse(model.canConnectDrive)
        model.clientSecret = "s1"
        XCTAssertTrue(model.canSaveCredentials)
        await model.saveCredentials()
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertNil(model.driveHint)
        XCTAssertTrue(model.canConnectDrive)
        XCTAssertEqual(model.secretPlaceholder, "Saved")
    }

    // MARK: Connecting to Google

    func testConnectDriveSuccess() async {
        await startDisconnected()
        drive.queue(.success(Account(email: "a@example.com", displayName: nil)))
        await model.connectDrive()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
        XCTAssertEqual(model.driveSentence, "Connected as a@example.com")
    }

    func testConnectDriveTimeoutShowsErrorAndAllowsRetry() async {
        await startDisconnected()
        drive.queue(.failure(.TimedOut))
        drive.queue(.success(Account(email: "a@example.com", displayName: nil)))
        await model.connectDrive()
        XCTAssertEqual(model.driveStatus, .error("The sign-in took too long. Try again."))
        XCTAssertEqual(model.driveError, "The sign-in took too long. Try again.")
        XCTAssertEqual(model.driveSentence, CloudSettingsModel.driveIntro, "the refusal is shown as a failure of its own")
        XCTAssertTrue(model.canConnectDrive, "Try Again")
        await model.connectDrive()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
    }

    func testEachDriveRefusalHasItsOwnSentence() async {
        await startDisconnected()
        let cases: [(CloudError, CloudSettingsModel.DriveStatus)] = [
            (.TimedOut, .error("The sign-in took too long. Try again.")),
            (.AccessDenied, .error("Google did not give access.")),
            (.Network("dns error for oauth2.example"), .error("No connection.")),
            (.StateMismatch, .error("Could not connect.")),
            (.Server(status: 500, message: "boom"), .error("Could not connect.")),
            (.Io("the browser could not be opened"), .error("Could not connect.")),
            (.ClientRejected, .error("Google did not accept the client ID or secret. Check them under Advanced.")),
            (.Cancelled, .disconnected),
        ]
        for (error, expected) in cases {
            drive.queue(.failure(error))
            await model.connectDrive()
            XCTAssertEqual(model.driveStatus, expected, "\(error)")
        }
    }

    /// While Google Drive is not set up, Advanced is open: what it holds is
    /// the way forward. Once set up, it starts closed.
    func testAnUnconfiguredDriveOpensAdvanced() async {
        XCTAssertEqual(model.driveStatus, .notConfigured)
        XCTAssertTrue(model.showsAdvanced, "no client ID")

        settings.googleClientID = Self.clientID
        model = makeModel()
        XCTAssertFalse(model.showsAdvanced, "set up")
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertFalse(model.showsAdvanced)

        // The secret is found missing only once the model asks.
        takeTheSecretAway()
        XCTAssertFalse(model.showsAdvanced)
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .notConfigured)
        XCTAssertTrue(model.showsAdvanced, "no client secret")

        // Closed by the person, it stays closed while nothing changes.
        model.showsAdvanced = false
        await model.refresh()
        XCTAssertFalse(model.showsAdvanced)
    }

    func testARejectedClientOpensAdvanced() async {
        await startDisconnected()
        XCTAssertFalse(model.showsAdvanced, "closed while Google Drive is set up")
        drive.queue(.failure(.TimedOut))
        await model.connectDrive()
        XCTAssertFalse(model.showsAdvanced, "a refusal that is not about the client leaves it")
        drive.queue(.failure(.ClientRejected))
        await model.connectDrive()
        XCTAssertEqual(model.driveError, "Google did not accept the client ID or secret. Check them under Advanced.")
        XCTAssertTrue(model.showsAdvanced, "where the client ID and secret are")
        XCTAssertTrue(model.canConnectDrive, "Try Again")
    }

    func testCancelConnectDriveReturnsToDisconnected() async {
        await startDisconnected()
        let connecting = await startConnecting()
        XCTAssertEqual(model.driveSentence, "Waiting for the browser…")
        model.cancelConnectDrive()
        await finish(connecting)
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertEqual(drive.calls, ["connect", "cancelConnect"])
    }

    func testASecondConnectWhileConnectingIsIgnored() async {
        await startDisconnected()
        let connecting = await startConnecting()
        XCTAssertFalse(model.canConnectDrive)
        await model.connectDrive()
        XCTAssertEqual(drive.calls, ["connect"], "the waiting sign-in is not replaced")
        XCTAssertEqual(model.driveStatus, .connecting)
        model.cancelConnectDrive()
        await finish(connecting)
    }

    func testSaveIsUnavailableAndIgnoredWhileConnecting() async {
        await startDisconnected()
        let connecting = await startConnecting()
        model.clientID = "new.apps.googleusercontent.com"
        XCTAssertFalse(model.canSaveCredentials)
        await model.saveCredentials()
        XCTAssertEqual(drive.calls, ["connect"], "a reload would end the waiting sign-in")
        XCTAssertEqual(settings.googleClientID, Self.clientID)
        model.cancelConnectDrive()
        await finish(connecting)
    }

    func testRefreshLeavesAWaitingSignInAlone() async {
        await startDisconnected()
        let connecting = await startConnecting()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .connecting, "no Connect button comes back while the browser is open")
        model.cancelConnectDrive()
        await finish(connecting)
        XCTAssertEqual(model.driveStatus, .disconnected)
    }

    func testDisconnectDriveClearsStatus() async {
        await startConnected()
        await model.disconnectDrive()
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertEqual(drive.calls, ["disconnect"])
        XCTAssertFalse(model.isDriveBusy)
    }

    func testWhileDriveDisconnectsNothingElseStarts() async {
        await startConnected()
        let hold = FakeCallHold()
        drive.disconnectHold = hold
        let held = expectation(description: "disconnect waits for Google")
        hold.onHeld = { held.fulfill() }
        let disconnecting = start("disconnectDrive") { [model] in await model?.disconnectDrive() }
        await fulfillment(of: [held], timeout: 5)
        XCTAssertTrue(model.isDriveBusy)
        model.clientID = "new.apps.googleusercontent.com"
        XCTAssertFalse(model.canSaveCredentials)
        await model.disconnectDrive()
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"), "the disconnect under way sets the status")
        hold.release()
        await finish(disconnecting)
        XCTAssertEqual(drive.calls, ["disconnect"])
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertFalse(model.isDriveBusy)
    }

    func testAFailedDisconnectThatForgotTheSignInSaysDisconnected() async {
        await startConnected()
        drive.failDisconnect(.Network("revoke failed"), forgets: true)
        await model.disconnectDrive()
        XCTAssertEqual(model.driveStatus, .disconnected, "the sign-in is gone from this Mac")
        XCTAssertNil(model.driveError)
        XCTAssertEqual(said, [])
    }

    func testAFailedDisconnectThatKeptTheSignInSaysSo() async {
        await startConnected()
        drive.failDisconnect(.Io("keychain"), forgets: false)
        await model.disconnectDrive()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
        XCTAssertEqual(model.driveError, "Could not disconnect.")
        XCTAssertEqual(said, ["Could not disconnect."])
        XCTAssertFalse(model.isDriveBusy)
        model.forgetTypedSecrets()
        XCTAssertNil(model.driveError, "the window closing drops it")

        await model.disconnectDrive()
        drive.ready = false
        await model.refresh()
        XCTAssertEqual(model.driveStatus, .disconnected)
        XCTAssertNil(model.driveError, "not left under Connect once the sign-in is gone")
    }

    func testALateRefreshAnswerIsDropped() async {
        await startDisconnected()
        let hold = FakeCallHold()
        let held = expectation(description: "refresh asks whether a sign-in is kept")
        hold.onHeld = { held.fulfill() }
        drive.holdNextReady(hold)
        let refreshing = start("refresh") { [model] in await model?.refresh() }
        await fulfillment(of: [held], timeout: 5)
        drive.queue(.success(Account(email: "a@example.com", displayName: nil)))
        await model.connectDrive()
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"))
        hold.release()
        await finish(refreshing)
        XCTAssertEqual(model.driveStatus, .connected(email: "a@example.com"), "the older answer, not signed in, is dropped")
    }

    func testALateAccountAnswerIsDropped() async {
        await startConnected()
        let hold = FakeCallHold()
        let held = expectation(description: "refresh asks Google for the account")
        hold.onHeld = { held.fulfill() }
        drive.holdNextAccount(hold)
        let refreshing = start("refresh") { [model] in await model?.refresh() }
        await fulfillment(of: [held], timeout: 5)
        await model.disconnectDrive()
        drive.queue(.success(Account(email: "b@example.com", displayName: nil)))
        await model.connectDrive()
        hold.release()
        await finish(refreshing)
        XCTAssertEqual(model.driveStatus, .connected(email: "b@example.com"), "the older account is not put back")
    }

    func testStatusChangesAreAnnounced() async {
        await startDisconnected()
        drive.queue(.success(Account(email: "a@example.com", displayName: nil)))
        await model.connectDrive()
        await model.disconnectDrive()
        drive.queue(.failure(.AccessDenied))
        await model.connectDrive()
        let connecting = await startConnecting()
        model.cancelConnectDrive()
        await finish(connecting)
        XCTAssertEqual(said, ["Connected as a@example.com", "Google did not give access.", "Sign-in cancelled."])
    }

    // MARK: Choosing

    func testPublicSharingWritesTheSetting() {
        XCTAssertTrue(model.sharePublicly)
        model.sharePublicly = false
        XCTAssertFalse(settings.sharePublicly)
    }

    func testTypedSecretsCanBeForgotten() async {
        secrets.refusesWrites = true
        model.clientID = Self.clientID
        model.clientSecret = "s1"
        await model.saveCredentials()
        XCTAssertNotNil(model.credentialsMessage)
        model.forgetTypedSecrets()
        XCTAssertEqual(model.clientSecret, "")
        XCTAssertNil(model.credentialsMessage, "the message about them goes with them")
    }

    // MARK: The tab

    func testTheGuideIsOnGitHub() {
        XCTAssertEqual(CloudSettingsModel.driveGuideURL.absoluteString,
                       "https://github.com/round-bytes/not-boring-screenshot/blob/main/docs/google-drive-setup.md")
    }

    func testTheCloudTabIsAlwaysListed() {
        let env = AppEnvironment(settings: settings, permission: FakePermission(), isCloudAvailable: false, inputs: .fake())
        let controller = SettingsWindowController(environment: env)
        XCTAssertTrue(controller.tabIdentifiers.contains("cloud"), "even with uploads off")
        controller.close()
    }
}
