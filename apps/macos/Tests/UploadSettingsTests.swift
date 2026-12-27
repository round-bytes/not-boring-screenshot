import XCTest
@testable import NotBoringScreenshot

final class UploadSettingsTests: XCTestCase {
    private var suiteName: String!
    private var fresh: UserDefaults!
    private var tmp: URL!
    /// A bundle with no Google client ID, so the app's own build settings do
    /// not reach these tests.
    private var bare: Bundle!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "UploadSettingsTests.\(UUID().uuidString)"
        fresh = UserDefaults(suiteName: suiteName)
        tmp = try makeTempFolder("UploadSettingsTests")
        bare = try makeBundle([:])
    }

    override func tearDown() {
        fresh.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tmp)
        super.tearDown()
    }

    /// A bundle on disk whose Info.plist holds `info`.
    private func makeBundle(_ info: [String: String]) throws -> Bundle {
        let contents = tmp.appendingPathComponent("\(UUID().uuidString).bundle/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: info.merging(["CFBundleIdentifier": "tests.upload"]) { a, _ in a },
                                                      format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        return try XCTUnwrap(Bundle(url: contents.deletingLastPathComponent()))
    }

    func testDefaults() {
        let settings = AppSettings(defaults: fresh, bundle: bare)
        XCTAssertEqual(settings.uploadDestination, .googleDrive); XCTAssertTrue(settings.sharePublicly)
        XCTAssertEqual(settings.cloudServerURL, ""); XCTAssertFalse(settings.uploadAfterRecording)
        XCTAssertEqual(settings.googleClientID, "")
    }

    func testValuesPersistAcrossInstances() {
        let a = AppSettings(defaults: fresh, bundle: bare)
        a.uploadDestination = .notBoringCloud; a.sharePublicly = false
        a.cloudServerURL = "https://cloud.example.com"; a.uploadAfterRecording = true
        let b = AppSettings(defaults: fresh, bundle: bare)
        XCTAssertEqual(b.uploadDestination, .notBoringCloud); XCTAssertFalse(b.sharePublicly)
        XCTAssertEqual(b.cloudServerURL, "https://cloud.example.com"); XCTAssertTrue(b.uploadAfterRecording)
    }

    func testAnUnknownStoredDestinationFallsBackToGoogleDrive() {
        fresh.set("dropbox", forKey: "uploadDestination")
        XCTAssertEqual(AppSettings(defaults: fresh, bundle: bare).uploadDestination, .googleDrive)
    }

    func testClientIDFallsBackToTheBundleValueOnlyWhenEmpty() throws {
        let bundled = try makeBundle(["NBSGoogleClientID": "bundled.apps.example"])
        let settings = AppSettings(defaults: fresh, bundle: bundled)
        XCTAssertEqual(settings.googleClientID, "bundled.apps.example")
        settings.googleClientID = "typed.apps.example"
        XCTAssertEqual(settings.googleClientID, "typed.apps.example")
        XCTAssertEqual(AppSettings(defaults: fresh, bundle: bundled).googleClientID, "typed.apps.example")
        XCTAssertEqual(AppSettings(defaults: fresh, bundle: bare).googleClientID, "typed.apps.example")
        settings.googleClientID = ""
        XCTAssertEqual(settings.googleClientID, "bundled.apps.example")
        XCTAssertEqual(AppSettings(defaults: fresh, bundle: bare).googleClientID, "")
    }

    func testTheClientIDIsTrimmedAndTheBundledOneIsNotStoredAgain() throws {
        let bundled = try makeBundle(["NBSGoogleClientID": " bundled.apps.example\n"])
        let settings = AppSettings(defaults: fresh, bundle: bundled)
        XCTAssertEqual(settings.googleClientID, "bundled.apps.example")
        settings.googleClientID = "  typed.apps.example\t"
        XCTAssertEqual(settings.googleClientID, "typed.apps.example")
        XCTAssertEqual(fresh.string(forKey: "googleClientID"), "typed.apps.example")
        // The build's own ID, however spaced, is not kept as an entered one.
        settings.googleClientID = "bundled.apps.example "
        XCTAssertEqual(fresh.string(forKey: "googleClientID"), "")
        XCTAssertEqual(settings.googleClientID, "bundled.apps.example")
        settings.googleClientID = "typed.apps.example"
        settings.googleClientID = " \n "
        XCTAssertEqual(fresh.string(forKey: "googleClientID"), "")
        XCTAssertEqual(settings.googleClientID, "bundled.apps.example")
        // A value stored with spaces reads without them.
        fresh.set("  old.apps.example ", forKey: "googleClientID")
        XCTAssertEqual(AppSettings(defaults: fresh, bundle: bare).googleClientID, "old.apps.example")
    }

    func testTheClientSecretIsTrimmed() throws {
        let secrets = MemorySecretStore()
        let bundled = try makeBundle(["NBSGoogleClientSecret": "  bundled-secret\n"])
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bundled), "bundled-secret")
        try secrets.set(key: GoogleCredentials.secretKey, value: "\ttyped-secret  ")
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bundled), "typed-secret")
        try secrets.set(key: GoogleCredentials.secretKey, value: "   ")
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bundled), "bundled-secret")
    }

    func testTheClientSecretComesFromTheKeychainElseTheBundle() throws {
        let secrets = MemorySecretStore()
        let bundled = try makeBundle(["NBSGoogleClientSecret": "bundled-secret"])
        XCTAssertEqual(GoogleCredentials.secretKey, "google.client_secret")
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bare), "")
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bundled), "bundled-secret")
        try secrets.set(key: GoogleCredentials.secretKey, value: "typed-secret")
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bundled), "typed-secret")
        try secrets.set(key: GoogleCredentials.secretKey, value: "")
        XCTAssertEqual(GoogleCredentials.clientSecret(secrets: secrets, bundle: bundled), "bundled-secret")
    }

    func testDestinationTitles() {
        XCTAssertEqual(UploadDestinationKind.googleDrive.title, "Google Drive")
        XCTAssertEqual(UploadDestinationKind.notBoringCloud.title, "Not Boring Cloud")
    }
}
