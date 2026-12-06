import Foundation
import XCTest
@testable import KLTravelCore

final class FakePlatform: TravelPlatform {
    var account: (String, String)? = nil
    var widgetRefreshes = 0
    var ocr = ""
    func currentLocation() async -> LocationFix? { nil }
    func batteryLevel() -> Int? { 80 }
    func notify(id: String, title: String, body: String, itemId: String?) {}
    func refreshWidget() { widgetRefreshes += 1 }
    func recognizeText(_ image: URL) async -> String { ocr }
    func googleAccount() -> (String, String)? { account }
    func googleAccessToken() async throws -> String { "tok" }
    var appVersion: String { "5.15.0" }
}

/// Ports of the logic parts of TripShareTest, ClaudeSetupTest, SharedUpdatesTest and BackupTest against TravelModel.
@MainActor
final class TravelModelTests: XCTestCase {
    func model() -> (TravelModel, FakePlatform) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tm-\(UUID().uuidString)")
        let env = AppEnv(prefs: Prefs(MemoryPrefStorage()), store: TravelStore(dir: dir), http: FakeTransport(), filesDir: dir)
        let m = TravelModel(env: env); let p = FakePlatform(); m.platform = p
        return (m, p)
    }
    let ev = EventEntity(id: "t3_e1a", date: "2026-12-04", startTime: "08:15", endTime: "10:40", type: "Flight", title: "AA 1234 DFW-LAS", location: "DFW",
                         address: "DFW Airport", flight: "AA1234", confirmation: "ABC123", cost: 166.9, transport: "", notes: "", tripId: 3)
    let hotel = HotelEntity(id: "t3_h9", name: "Aria", address: "3730 Las Vegas Blvd S", checkInDate: "2026-12-04", checkInTime: "15:00", checkOutDate: "2026-12-07",
                            checkOutTime: "11:00", confirmation: "HX55", phone: "", cost: 612.5, notes: "", tripId: 3)

    func testFreshInstallAndSharedTripWithNoSetup() async {
        let (m, _) = model()
        XCTAssertTrue(m.showSetup); XCTAssertTrue(m.showTrips)
        m.receiveShared(TripShare.encode(name: "Vegas", sheetUrl: "", events: [ev], hotels: [hotel], appVersion: "5.15.0", from: "Luis"))
        XCTAssertEqual(m.pendingShare?.name, "Vegas"); XCTAssertNil(m.pendingShareExisting)
        m.acceptShared()
        XCTAssertEqual(m.activeTrip?.name, "Vegas"); XCTAssertFalse(m.showSetup); XCTAssertNil(m.pendingShare)
        XCTAssertEqual(m.items.filter { $0.kind == .FLIGHT }.count, 1); XCTAssertEqual(m.hotels.single.confirmation, "HX55")
        XCTAssertTrue(m.prefs.isShared(m.activeTrip!.id))
        XCTAssertTrue(m.syncMessage!.hasPrefix("Added Vegas: 1 event, 1 stay"))
        m.receiveShared("not a trip"); XCTAssertEqual(m.syncMessage, "That isn't a shared KL Travel trip.")
    }

    func testSetupLinkSavesEverything() async {
        let (m, _) = model()
        XCTAssertFalse(m.receiveSetup("hello")); XCTAssertTrue(m.syncMessage!.contains("No KL Travel setup link"))
        XCTAssertTrue(m.receiveSetup("Here: kltravel://setup?maps=AIzaSyA1b2C3d4E5f6G7h8I9j0KlMnOpQrStUvW&currency=usd&lounges=AMEX"))
        m.applySetup()
        XCTAssertEqual(m.prefs.fxDefaultTo, "USD"); XCTAssertTrue(m.prefs.setupDone); XCTAssertFalse(m.showSetup)
        XCTAssertEqual(m.prefs.loungePrograms, [.AMEX]); XCTAssertTrue(m.syncMessage!.hasPrefix("Set up from Claude: Maps key, currency USD, 1 lounge membership"))
    }

    func testSyncMessagesForSharedTrips() async {
        let (m, _) = model()
        let t = m.prefs.addTrip("Tokyo", "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789/edit")
        m.syncer = { _ in .success(SyncResult(events: 3, hotels: 1, warnings: [], changed: false)) }
        m.selectTrip(t.id); m.prefs.setShared(t.id, true); m.prefs.setSharedFrom(t.id, "Luis")
        for _ in 0..<50 { await Task.yield() }
        while m.syncing { try? await Task.sleep(nanoseconds: 1_000_000) }
        m.syncer = { _ in .success(SyncResult(events: 3, hotels: 1, warnings: [], changed: true)) }
        await m.syncNow(silent: true)
        XCTAssertEqual(m.syncMessage, "Tokyo was updated by Luis.")
        m.syncer = { _ in .failure(KLError("Can't open the sheet (HTTP 403).")) }
        m.syncMessage = nil
        await m.syncNow(silent: true)
        XCTAssertNil(m.syncMessage, "a quiet sync of a shared trip doesn't nag")
        await m.syncNow()
        XCTAssertTrue(m.syncMessage!.hasPrefix("Not getting updates: ask Luis to share the sheet by link"))
        m.syncer = { _ in .success(SyncResult(events: 3, hotels: 1, warnings: ["Events row 4 skipped"], changed: false)) }
        await m.syncNow()
        XCTAssertEqual(m.syncMessage, "Synced 3 events, 1 lodging (1 warnings: Events row 4 skipped)")
    }

    func testBackupRestoreAndExpenses() async {
        let (m, _) = model()
        m.prefs.mapsKey = "AIzaKEY"; m.addTrip("Japan", "")
        m.addExpense("Food", 12.5, "Ramen")
        let text = m.backupText()
        let (m2, _) = model()
        m2.restoreBackup(text)
        XCTAssertEqual(m2.prefs.mapsKey, "AIzaKEY"); XCTAssertEqual(m2.activeTrip?.name, "Japan")
        XCTAssertEqual(m2.expenses.single.note, "Ramen"); XCTAssertTrue(m2.syncMessage!.hasPrefix("Restored"))
        m2.deleteExpense(m2.expenses[0]); XCTAssertTrue(m2.expenses.isEmpty)
    }

    func testCurrencyTextAndVault() async {
        let (m, _) = model()
        m.setFxForTest(["JPY>USD": 0.0066])
        XCTAssertEqual(m.costInUsd(25000, "JPY", "")!, 165, accuracy: 0.01)
        XCTAssertTrue(m.costText(25000, "JPY", "").contains("≈"))
        m.importDoc(Data("x".utf8), name: "p.pdf", mime: "application/pdf", label: "Passport")
        XCTAssertEqual(m.vaultIndex().single.label, "Passport")
        m.importDoc(Data("x".utf8), name: "a.zip", mime: "application/zip", label: "Other")
        XCTAssertEqual(m.syncMessage, "Only PDF and photo files can be added.")
        let id = m.vaultIndex()[0].id
        m.setDocExpiry(id, "2000-01-01"); XCTAssertEqual(m.expiryWarnings().single.level, .EXPIRED)
        m.deleteDoc(id); XCTAssertTrue(m.vaultIndex().isEmpty)
        XCTAssertNil(m.addShots("k1", jpegs: [Data("j".utf8)])); XCTAssertEqual(m.shotsFor("k1").count, 1); XCTAssertEqual(m.shotKeys, ["k1"])
        m.deleteShot(m.shotsFor("k1")[0]); XCTAssertTrue(m.shotKeys.isEmpty)
    }
}
