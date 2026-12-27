import XCTest
@testable import NotBoringScreenshot

/// Uses the login Keychain of whoever runs the suite, under service names of
/// its own. Every item a test creates is deleted afterwards, also when the
/// test fails; no other item is read.
final class KeychainSecretStoreTests: XCTestCase {
    private static let service = "com.roundbytes.notboringscreenshot.tests.cloud"
    private var store: KeychainSecretStore!

    override func setUp() {
        super.setUp()
        store = tracked(KeychainSecretStore(service: Self.service), keys: ["k"])
    }

    /// Deletes `keys` from `store` when the test ends, however it ends.
    private func tracked(_ store: KeychainSecretStore, keys: [String]) -> KeychainSecretStore {
        addTeardownBlock {
            for key in keys { try? store.delete(key: key) }
        }
        return store
    }

    func testSetGetOverwriteDelete() throws {
        try store.set(key: "k", value: "a"); XCTAssertEqual(store.get(key: "k"), "a")
        try store.set(key: "k", value: "b"); XCTAssertEqual(store.get(key: "k"), "b")
        try store.delete(key: "k"); XCTAssertNil(store.get(key: "k")); XCTAssertNoThrow(try store.delete(key: "k"))
    }

    func testServicesDoNotSeeEachOthersKeys() throws {
        let other = tracked(KeychainSecretStore(service: Self.service + ".other"), keys: ["k"])
        try store.set(key: "k", value: "a")
        XCTAssertNil(other.get(key: "k"))
        try other.set(key: "k", value: "b")
        XCTAssertEqual(store.get(key: "k"), "a")
        XCTAssertEqual(other.get(key: "k"), "b")
    }

    func testAValueWithNonASCIIRoundTrips() throws {
        let value = "Grüße, 東京 🔑\nzweite Zeile"
        try store.set(key: "k", value: value)
        XCTAssertEqual(store.get(key: "k"), value)
    }

    func testTheAppsServiceIsItsBundleIdentifierWithACloudSuffix() {
        XCTAssertEqual(KeychainSecretStore.forApp().service, "\(Bundle.main.bundleIdentifier ?? "").cloud")
    }
}
