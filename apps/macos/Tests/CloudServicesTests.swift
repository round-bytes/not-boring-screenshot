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

/// How the two upload services are set up and when they are ready. Nothing
/// here reaches the network: the protocols are tested in the core.
final class CloudServicesTests: XCTestCase {
    private var suiteName: String!
    private var settings: AppSettings!
    private var secrets: MemorySecretStore!
    private let file = UploadFile(url: URL(fileURLWithPath: "/nonexistent/capture.png"), name: "capture.png", mimeType: "image/png")

    override func setUp() {
        super.setUp()
        suiteName = "CloudServicesTests.\(UUID().uuidString)"
        // The test bundle carries no Google client ID, whatever the app was built with.
        settings = AppSettings(defaults: UserDefaults(suiteName: suiteName)!, bundle: Bundle(for: Self.self))
        secrets = MemorySecretStore()
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    /// What the core stores for a connection: the token and the address it was issued for.
    private func connection(for origin: String) -> String {
        #"{"origin":"\#(origin)","token":"t0ken"}"#
    }

    private func assertUploadIsNotConfigured(_ destination: UploadDestination, _ message: String = "",
                                             file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await destination.upload(self.file, makePublic: true, progress: { _ in }, cancel: CancelToken())
            XCTFail("the upload went ahead \(message)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? CloudError, .NotConfigured, message, file: file, line: line)
        }
    }

    // MARK: Google Drive

    func testDriveIsNotConfiguredWithoutAClientID() async throws {
        let drive = DriveService(settings: settings, secrets: secrets)
        XCTAssertEqual(drive.kind, .googleDrive)
        XCTAssertFalse(drive.isConfigured); XCTAssertFalse(drive.isReady)
        try secrets.set(key: "google.refresh_token", value: "r")
        XCTAssertFalse(drive.isReady)
        await assertUploadIsNotConfigured(drive)
        let account = await drive.account()
        XCTAssertNil(account)
    }

    func testDriveIsReadyOnlyWithAClientIDAndAStoredToken() throws {
        settings.googleClientID = "client.apps.example"
        let drive = DriveService(settings: settings, secrets: secrets)
        XCTAssertTrue(drive.isConfigured); XCTAssertFalse(drive.isReady)
        try secrets.set(key: "google.refresh_token", value: "r")
        XCTAssertTrue(drive.isReady)
        try secrets.delete(key: "google.refresh_token")
        XCTAssertFalse(drive.isReady)
    }

    func testReloadConfigurationPicksUpANewClientID() throws {
        try secrets.set(key: "google.refresh_token", value: "r")
        let drive = DriveService(settings: settings, secrets: secrets)
        settings.googleClientID = "client.apps.example"
        XCTAssertFalse(drive.isConfigured, "only a reload reads the settings again")
        drive.reloadConfiguration()
        XCTAssertTrue(drive.isConfigured); XCTAssertTrue(drive.isReady)
        settings.googleClientID = ""
        drive.reloadConfiguration()
        XCTAssertFalse(drive.isConfigured); XCTAssertFalse(drive.isReady)
    }

    func testCancelConnectWithoutASignInIsHarmless() {
        DriveService(settings: settings, secrets: secrets).cancelConnect()
        settings.googleClientID = "client.apps.example"
        let drive = DriveService(settings: settings, secrets: secrets)
        drive.cancelConnect()
        drive.cancelConnect()
        XCTAssertTrue(drive.isConfigured); XCTAssertFalse(drive.isReady)
    }

    // MARK: Not Boring Cloud

    func testCloudIsNotConfiguredForAnUnusableAddress() async throws {
        try secrets.set(key: "cloud.token", value: connection(for: "http://example.com"))
        for address in ["", "http://example.com", "ftp://x"] {
            settings.cloudServerURL = address
            let cloud = CloudService(settings: settings, secrets: secrets)
            XCTAssertEqual(cloud.kind, .notBoringCloud)
            XCTAssertFalse(cloud.isConfigured, address); XCTAssertFalse(cloud.isReady, address)
            await assertUploadIsNotConfigured(cloud, address)
            let instance = await cloud.instance()
            XCTAssertNil(instance, address)
        }
    }

    func testCloudIsReadyOnlyWithAUsableAddressAndATokenStoredForThatAddress() throws {
        settings.cloudServerURL = "https://cloud.example.com"
        let cloud = CloudService(settings: settings, secrets: secrets)
        XCTAssertTrue(cloud.isConfigured); XCTAssertFalse(cloud.isReady)
        try secrets.set(key: "cloud.token", value: connection(for: "https://other.example.com"))
        XCTAssertFalse(cloud.isReady, "a token for another address does not count")
        try secrets.set(key: "cloud.token", value: connection(for: "https://cloud.example.com"))
        XCTAssertTrue(cloud.isReady)
        settings.cloudServerURL = "https://other.example.com"
        cloud.reloadConfiguration()
        XCTAssertTrue(cloud.isConfigured); XCTAssertFalse(cloud.isReady)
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
            do {
                try await cloud.disconnect()
                XCTFail("the failure was lost")
            } catch {
                XCTAssertEqual(error as? CloudError, .Store(message))
            }
        }
    }

    // MARK: Blocking calls

    @MainActor
    func testBlockingCallNeverRunsOnTheMainThread() async throws {
        let onMain = try await BlockingCall.run { Thread.isMainThread }
        XCTAssertFalse(onMain)
        do {
            _ = try await BlockingCall.run { () throws -> Int in throw CloudError.Cancelled }
            XCTFail("the error was lost")
        } catch {
            XCTAssertEqual(error as? CloudError, .Cancelled)
        }
    }
}
