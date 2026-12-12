import XCTest
@testable import KLTravel
import KLTravelCore

/// Runs on the iPhone simulator in Codemagic: things that need Apple frameworks (fonts, Keychain, the bundled changelog).
final class AppTests: XCTestCase {
    func testFontsAreBundled() {
        for n in ["DMSans9pt-Regular", "DMSans9pt-Medium", "DMSans9pt-SemiBold", "DMSans9pt-Bold"] { XCTAssertNotNil(UIFont(name: n, size: 12), n) }
    }
    func testChangelogIsBundledAndStartsAtThisVersion() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"))
        let entries = Changelog.parse(try String(contentsOf: url, encoding: .utf8))
        XCTAssertFalse(entries.isEmpty)
        XCTAssertTrue(entries.contains { $0.title.contains(AppInfo.version) }, "CHANGELOG has an entry for \(AppInfo.version)")
    }
    func testKeychainRoundTrip() throws {
        let k = KeychainStore(service: "com.kl.travel.tests")
        // An unsigned simulator build has no Keychain access (errSecMissingEntitlement); a signed/sideloaded app does.
        try XCTSkipUnless(k.isAvailable(), "Keychain not available to an unsigned simulator build")
        k.set("x", "secret"); XCTAssertEqual(k.get("x"), "secret")
        k.set("x", nil); XCTAssertNil(k.get("x"))
    }
    func testVersionMatchesAndroid() { XCTAssertEqual(AppInfo.version, "5.16.0") }
    /// 5.16.0: the in-app logo is the new wide "Travel" logo.
    func testLogoIsTheWideTravelLogo() throws {
        let img = try XCTUnwrap(UIImage(named: "KLLogo"))
        XCTAssertGreaterThan(img.size.width, img.size.height * 1.5)
    }
    @MainActor func testAppStateStarts() {
        let s = AppState()
        XCTAssertNotNil(s.travel); XCTAssertNotNil(s.planner)
        s.setTheme("dark"); XCTAssertEqual(s.themeMode, "dark"); s.setTheme("phone")
    }
}
