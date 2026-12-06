import Foundation
import XCTest
@testable import KLTravelCore

/// An in-memory Group tab shared by several "phones" (port of FakeGroupStore).
final class FakeGroupStore: GroupStore, @unchecked Sendable {
    var rows: [GroupMember] = []
    var failWith: Error?
    var pings: [(String, String)] = []
    var added: [String] = []
    var batterySaves: [(String, Int)] = []
    func read(_ sheetId: String) async throws -> [GroupMember] { rows.enumerated().map { var m = $0.element; m.row = $0.offset + 2; return m } }
    func save(_ sheetId: String, _ m: GroupMember) async throws {
        if let e = failWith { throw e }
        if let i = rows.firstIndex(where: { $0.key == m.key }) {
            var n = m; n.pingFrom = rows[i].pingFrom; n.pingAt = rows[i].pingAt; n.lowBatteryAt = m.lowBatteryAt ?? rows[i].lowBatteryAt; rows[i] = n
        } else { rows.append(m) }
    }
    func ping(_ sheetId: String, _ target: GroupMember, from: String, at: Date) async throws {
        if let e = failWith { throw e }
        let i = rows.firstIndex { $0.key == target.key }!
        rows[i].pingFrom = from; rows[i].pingAt = at; pings.append((target.key, from))
    }
    func addPerson(_ sheetId: String, _ email: String) async throws { if let e = failWith { throw e }; added.append(email) }
    func saveBattery(_ sheetId: String, _ email: String, level: Int, at: Date) async throws -> Bool {
        if let e = failWith { throw e }
        guard let i = rows.firstIndex(where: { $0.key == email.trimmed.lowercased() }) else { return false }
        rows[i].battery = level; rows[i].batteryAt = at; batterySaves.append((email, level)); return true
    }
}

@MainActor
final class GroupControllerTests: XCTestCase {
    var prefs = Prefs(MemoryPrefStorage())
    var clock = TripGroup.time("2027-02-23T08:00:00Z")!
    override func setUp() async throws { prefs = Prefs(MemoryPrefStorage()); clock = TripGroup.time("2027-02-23T08:00:00Z")! }

    func phone(_ store: GroupStore, _ email: String, _ name: String, fix: LocationFix? = LocationFix(35.6, 139.7, 12), battery: Int = 80, signedIn: Bool = true) -> GroupController {
        let g = GroupController(prefs: prefs, store: store, me: { signedIn ? (email, name) : nil }, locate: { fix }, batteryLevel: { battery }, sheetId: { "SHEET" })
        g.owner = { "Luis" }; g.now = { [unowned self] in self.clock }
        return g
    }

    func testPingAndAnswer() async throws {
        let store = FakeGroupStore()
        let luis = phone(store, "luis@gmail.com", "Luis")
        let sabrina = phone(store, "sabrina@gmail.com", "Sabrina", fix: LocationFix(35.66, 139.70, 8))
        let ana = phone(store, "ana@gmail.com", "Ana")
        sabrina.method = .TRIP_SHEET
        prefs.putLong("groupOn_SHEET", 1)
        let s1 = await sabrina.send("SHEET", low: false); XCTAssertTrue(s1)
        let first = store.rows.first { $0.key == "sabrina@gmail.com" }!.updated
        ana.method = .GOOGLE_MAPS; ana.mapsLink = "https://maps.app.goo.gl/Ana1"
        let s2 = await ana.send("SHEET", low: false); XCTAssertTrue(s2)
        XCTAssertNil(store.rows.first { $0.key == "ana@gmail.com" }!.lat)
        luis.method = .TRIP_SHEET
        clock = clock.addingTimeInterval(600)
        await luis.openOnce()
        XCTAssertEqual(store.pings.map { "\($0.0)>\($0.1)" }, ["sabrina@gmail.com>Luis"])
        let pinged = try await store.read("SHEET").first { $0.key == "sabrina@gmail.com" }
        XCTAssertTrue(TripGroup.needsAnswer(pinged))
        clock = clock.addingTimeInterval(30)
        await sabrina.answerIfAsked()
        let s = try await store.read("SHEET").first { $0.key == "sabrina@gmail.com" }!
        XCTAssertTrue(s.updated! > first!); XCTAssertFalse(TripGroup.needsAnswer(s))
        await luis.openOnce()
        XCTAssertEqual(store.pings.count, 1, "looking again right away doesn't re-ping")
    }

    func testSharingOnOffGoogleMapsAndNoEdit() async {
        let store = FakeGroupStore()
        let p = phone(store, "sabrina@gmail.com", "Sabrina"); p.method = .TRIP_SHEET
        await p.setSharing(true); XCTAssertNotNil(store.rows.single.lat)
        await p.setSharing(false); XCTAssertNil(store.rows.single.lat); XCTAssertFalse(p.isOn())
        prefs = Prefs(MemoryPrefStorage())
        let s2 = FakeGroupStore()
        let l = phone(s2, "luis@gmail.com", "Luis")
        XCTAssertEqual(l.method, .GOOGLE_MAPS)
        await l.setSharing(true)
        XCTAssertTrue(s2.rows.isEmpty); XCTAssertTrue(l.message!.contains("Google Maps location-sharing link"))
        l.mapsLink = "https://maps.app.goo.gl/Luis1"; await l.shareNow()
        XCTAssertEqual(s2.rows.single.mapsLink, "https://maps.app.goo.gl/Luis1")
        prefs = Prefs(MemoryPrefStorage())
        let s3 = FakeGroupStore(); s3.failWith = GroupException(GroupException.NO_EDIT)
        let n = phone(s3, "sabrina@gmail.com", "Sabrina"); n.method = .TRIP_SHEET
        await n.setSharing(true)
        XCTAssertEqual(n.message, "You can't write to this trip's sheet yet. Ask Luis to add sabrina@gmail.com (Group > Add someone).")
    }

    func testFivePercentOnceUntilCharged() async {
        let store = FakeGroupStore()
        let p = phone(store, "luis@gmail.com", "Luis", battery: 5)
        p.mapsLink = "https://maps.app.goo.gl/Luis1"
        prefs.putLong("groupOn_SHEET", 1)
        await p.onBattery(6); XCTAssertEqual(store.batterySaves.count, 0); XCTAssertNil(store.rows.first?.lowBatteryAt)
        store.rows = []
        await p.onBattery(5)
        let r = store.rows.single
        XCTAssertEqual(r.lowBatteryAt, clock); XCTAssertEqual(r.battery, 5); XCTAssertNotNil(r.lat)
        store.rows = []
        await p.onBattery(4); XCTAssertTrue(store.rows.isEmpty)
        await p.onBattery(60); store.rows = []; await p.onBattery(5); XCTAssertEqual(store.rows.count, 1)
        prefs.putLong("groupOn_SHEET", 0); store.rows = []; await p.onBattery(60); await p.onBattery(5)
        XCTAssertTrue(store.rows.isEmpty)
    }

    func testBatteryFreshness() async {
        let store = FakeGroupStore()
        prefs.putLong("groupOn_SHEET", 1)
        store.rows.append(GroupMember(name: "Luis", email: "luis@gmail.com", method: .GOOGLE_MAPS, mapsLink: "https://maps.app.goo.gl/x", battery: 36, updated: clock.addingTimeInterval(-3 * 3600)))
        let g = phone(store, "luis@gmail.com", "Luis")
        g.appOpened(); await g.onBattery(88)
        XCTAssertEqual(store.batterySaves.map { $0.1 }, [88]); XCTAssertEqual(store.rows.single.batteryAt, clock)
        await g.onBattery(87)
        clock = clock.addingTimeInterval(11 * 60); await g.onBattery(85)
        XCTAssertEqual(store.batterySaves.count, 1)
        await g.onBattery(82); XCTAssertEqual(store.batterySaves.count, 2)
        clock = clock.addingTimeInterval(60); await g.onBattery(70); XCTAssertEqual(store.batterySaves.count, 2)
        clock = clock.addingTimeInterval(20 * 60); g.appOpened(); await g.onBattery(70); XCTAssertEqual(store.batterySaves.count, 3)
        g.appOpened(); await g.onBattery(70); XCTAssertEqual(store.batterySaves.count, 3)
    }

    func testBackgroundLowBattery() async throws {
        let store = FakeGroupStore()
        let now = clock
        var r = try await LowAlert.lowBatteryInBackground(prefs, store, "SHEET", me: ("luis@gmail.com", "Luis"), level: 5, now: now)
        XCTAssertEqual(r, "not on the group map")
        prefs.putLong("groupOn_SHEET", 1)
        LastFix.save(prefs, LocationFix(1, 2, 3), now.addingTimeInterval(-600))
        r = try await LowAlert.lowBatteryInBackground(prefs, store, "SHEET", me: ("luis@gmail.com", "Luis"), level: 5, now: now)
        XCTAssertEqual(r, "sent last spot"); XCTAssertEqual(store.rows.single.lat, 1)
        r = try await LowAlert.lowBatteryInBackground(prefs, store, "SHEET", me: ("luis@gmail.com", "Luis"), level: 4, now: now)
        XCTAssertEqual(r, "already sent")
        prefs.putStr("groupLowRepeat", "ONCE_A_DAY")
        r = try await LowAlert.lowBatteryInBackground(prefs, store, "SHEET", me: ("luis@gmail.com", "Luis"), level: 4, now: now.addingTimeInterval(86400 * 2))
        XCTAssertEqual(r, "sent last spot")
    }
}
