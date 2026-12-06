import Foundation
import XCTest
@testable import KLTravelCore

/// A fake network: answers by the first matching URL fragment, and records every request.
final class FakeTransport: Transport, @unchecked Sendable {
    var routes: [(String, HttpResult)] = []
    var requests: [(String, String, [String: String], String?)] = []
    func on(_ fragment: String, _ code: Int = 200, _ body: String) { routes.append((fragment, HttpResult(code, body))) }
    func send(_ method: String, _ url: String, headers: [String: String], body: String?) async throws -> HttpResult {
        requests.append((method, url, headers, body))
        if let r = routes.first(where: { url.contains($0.0) }) { return r.1 }
        throw URLError(.cannotFindHost)
    }
}

final class ServiceTests: XCTestCase {
    func env(_ http: FakeTransport) -> AppEnv {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("klt-\(UUID().uuidString)")
        return AppEnv(prefs: Prefs(MemoryPrefStorage()), store: TravelStore(dir: dir), http: http, filesDir: dir, bundleId: "com.kl.travel")
    }

    func testSheetSyncUsesCsvExportAndScopesIds() async throws {
        let http = FakeTransport()
        let e = env(http)
        let sheet = "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789/edit"
        let t = e.prefs.addTrip("Vegas", sheet); e.prefs.activeTripId = t.id
        http.on("/edit", 200, "items.push({name: \"Events\", pageUrl: \"x\", gid: \"11\"}); items.push({name: \"Lodging\", pageUrl: \"x\", gid: \"22\"});")
        http.on("gid=11", 200, "Date,Start Time,End Time,Type,Title,Location\n2026-12-04,7:30 PM,,Dinner,Dinner at Carbone,Carbone\n")
        http.on("gid=22", 200, "Hotel Name,Address,Check-in date,Check-in time,Check-out date,Check-out time\nAria,3730 Las Vegas Blvd,2026-12-04,3:00 PM,2026-12-07,11:00 AM\n")
        let repo = SheetRepository(store: e.store, prefs: e.prefs, http: http)
        let r = try await repo.sync().get()
        XCTAssertEqual(r.events, 1); XCTAssertEqual(r.hotels, 1); XCTAssertTrue(r.changed)
        XCTAssertEqual(e.store.events(t.id).single.startTime, "19:30")
        XCTAssertEqual(e.store.hotels(t.id).single.name, "Aria")
        XCTAssertTrue(e.store.events(t.id).single.id.hasPrefix("t\(t.id)_") || t.id == 1)
        XCTAssertEqual(http.requests.first?.2["User-Agent"]?.contains("Windows"), true)
        let again = try await repo.sync().get()
        XCTAssertFalse(again.changed)
        XCTAssertGreaterThan(e.prefs.lastSync, 0)
    }

    func testPrivateSheetSaysHowToShare() async {
        let http = FakeTransport()
        let e = env(http)
        e.prefs.activeTripId = e.prefs.addTrip("X", "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789/edit").id
        http.on("/edit", 200, "<html>")
        http.on("gviz", 403, "")
        let r = await SheetRepository(store: e.store, prefs: e.prefs, http: http).sync()
        guard case .failure(let err) = r else { return XCTFail() }
        XCTAssertTrue("\(err)".contains("Anyone with the link"))
    }

    func testFlightParsers() throws {
        let adb = """
        [{"status":"Delayed","departure":{"airport":{"iata":"TPE"},"terminal":"2","gate":"C5","scheduledTime":{"utc":"2027-02-20 02:00Z","local":"2027-02-20 10:00+08:00"},
          "revisedTime":{"utc":"2027-02-20 02:35Z","local":"2027-02-20 10:35+08:00"}},"arrival":{"airport":{"iata":"MNL"},"scheduledTime":{"local":"2027-02-20 12:20+08:00"}},
          "aircraft":{"model":"Airbus A321"}}]
        """
        let f = FlightClient.parseAeroDataBox(adb, "BR271")!
        XCTAssertEqual(f.delayMin, 35); XCTAssertEqual(f.depEstimated, "10:35"); XCTAssertEqual(f.depGate, "C5"); XCTAssertEqual(f.aircraft, "Airbus A321")
        XCTAssertTrue(f.isDelayed); XCTAssertEqual(f.headline(), "Delayed · +35 min")
        XCTAssertEqual(f.detailLine(), "Depart T2 Gate C5 · Now departs 10:35 (was 10:00)")
        XCTAssertNil(FlightClient.parseAeroDataBox("[]", "X1"))
        let avs = "{\"data\":[{\"flight_date\":\"2027-02-20\",\"flight_status\":\"scheduled\",\"departure\":{\"iata\":\"DFW\",\"delay\":null,\"scheduled\":\"2027-02-20T08:15:00+00:00\"},\"arrival\":{\"iata\":\"LAS\"},\"aircraft\":null}]}"
        let a = try FlightClient.parseAviationStack(avs, "AA1", d(2027, 2, 20))!
        XCTAssertEqual(a.depScheduled, "08:15"); XCTAssertNil(a.delayMin); XCTAssertNil(a.aircraft)
        XCTAssertThrowsError(try FlightClient.parseAviationStack("{\"error\":{\"message\":\"bad key\"}}", "AA1", d(2027, 2, 20)))
    }

    func testFlightKeyAndCapChecks() async {
        let e = env(FakeTransport())
        do { _ = try await FlightClient.fetch(e.prefs, "BR49", d(2027, 1, 1), http: e.http); XCTFail() } catch { XCTAssertTrue("\(error)".contains("Add a flight API key")) }
        e.prefs.flightKey = "0123456789abcdef"; e.prefs.flightMonthlyCap = 0
        do { _ = try await FlightClient.fetch(e.prefs, "BR49", d(2027, 1, 1), http: e.http); XCTFail() } catch { XCTAssertTrue("\(error)".contains("limit reached")) }
    }

    func testRoutesRequestAndParse() async throws {
        let http = FakeTransport()
        let e = env(http)
        e.prefs.mapsKey = "AIzaSyA1b2C3d4E5f6G7h8I9j0KlMnOpQrStUvW"
        RouteCache.shared.clear()
        http.on("computeRoutes", 200, "{\"routes\":[{\"duration\":\"1500s\",\"staticDuration\":\"1200s\",\"distanceMeters\":15000,\"polyline\":{\"encodedPolyline\":\"_p~iF~ps|U_ulLnnqC_mqNvxq`@\"},\"legs\":[{\"startLocation\":{\"latLng\":{\"latitude\":38.5,\"longitude\":-120.2}}}]}]}")
        let r = try await RoutesClient.compute(e, .address("Hotel"), .address("DFW Airport"), .DRIVE, eventStart: nil)
        XCTAssertEqual(r.durationSec, 1500); XCTAssertEqual(r.trafficDelayMin, 5); XCTAssertEqual(r.path.count, 3); XCTAssertEqual(r.start, LatLng(38.5, -120.2))
        let req = http.requests.single
        XCTAssertEqual(req.2["X-Ios-Bundle-Identifier"], "com.kl.travel"); XCTAssertTrue(req.3!.contains("TRAFFIC_AWARE"))
        _ = try await RoutesClient.compute(e, .address("hotel "), .address("DFW Airport"), .DRIVE, eventStart: nil)
        XCTAssertEqual(http.requests.count, 1, "second ask comes from the cache")
        XCTAssertEqual(GoogleUsage.used(e.prefs, .ROUTES), 1)
    }

    func testLoungesAndCurrency() async throws {
        XCTAssertEqual(LoungeClient.airportCodes("Taipei Taoyuan (TPE) T2", "BR271 TPE → MNL"), ["TPE", "MNL"])
        let all = [Lounge(id: "1", name: "EVA Air Infinity Lounge", address: "", lat: 25.08, lng: 121.23, mapsUri: nil),
                   Lounge(id: "2", name: "Starbucks", address: "", lat: 25.08, lng: 121.23, mapsUri: nil),
                   Lounge(id: "3", name: "Plaza Premium Lounge", address: "", lat: 25.5, lng: 121.23, mapsUri: nil)]
        XCTAssertEqual(LoungeClient.filterLounges(all, 25.08, 121.23).map { $0.id }, ["1"])

        let http = FakeTransport()
        let e = env(http)
        http.on("frankfurter", 200, "[{\"date\":\"2027-01-02\",\"base\":\"USD\",\"quote\":\"PHP\",\"rate\":58.1}]")
        let r = try await CurrencyClient.rate(e.prefs, "usd", "php", http: http)
        XCTAssertEqual(r.rate, 58.1); XCTAssertFalse(r.stale)
        http.routes = []
        let cachedRate = try await CurrencyClient.rate(e.prefs, "USD", "PHP", http: http)
        XCTAssertEqual(cachedRate.rate, 58.1)
        let rev = try await CurrencyClient.rate(e.prefs, "PHP", "USD", http: http)
        XCTAssertTrue(rev.stale); XCTAssertEqual(rev.rate, 1 / 58.1, accuracy: 1e-9)
    }

    func testWeatherPlanDaysAndPhotoUrl() {
        func ev(_ day: Int, _ loc: String, flight: Bool = false) -> TripItem {
            TripItem(id: "\(day)\(loc)", kind: flight ? .FLIGHT : .EVENT, type: "x", title: "t", location: loc, address: "", date: d(2027, 3, day),
                     start: nil, end: nil, flight: flight ? "BR1" : "", confirmation: "", phone: "", cost: nil, transport: "", notes: "")
        }
        let p = WeatherClient.planDays([ev(1, "Tokyo"), ev(1, "Tokyo"), ev(1, "Yokohama"), ev(2, ""), ev(3, "", flight: true), ev(4, "")])
        XCTAssertEqual(p.map { "\($0.0.day)\($0.1)" }, ["1Tokyo", "2Tokyo"])
        let u = TransportPhotoClient.searchUrl("EVA Air Boeing 787-9")
        XCTAssertTrue(u.contains("gsrsearch=EVA+Air+Boeing+787-9+filetype%3Abitmap")); XCTAssertFalse(u.contains(" "))
        XCTAssertEqual(TransportPhotoClient.cacheName("air|eva air|7879"), TransportPhotoClient.cacheName(" AIR|Eva Air|7879 "))
        XCTAssertEqual(TransportPhotoClient.cacheName("x").count, 24)
    }

    func testPrefsAndStore() {
        let p = Prefs(MemoryPrefStorage())
        XCTAssertTrue(p.trips().isEmpty); XCTAssertTrue(p.isFreshInstall())
        p.sheetUrl = "https://docs.google.com/spreadsheets/d/abc/edit"
        XCTAssertEqual(p.activeTrip()?.name, "My trip")
        let t2 = p.addTrip("Japan", ""); p.setShared(t2.id, true); XCTAssertTrue(p.isShared(t2.id))
        p.deleteTrip(t2.id); XCTAssertFalse(p.isShared(t2.id))
        p.sharedCheckMin = 20; XCTAssertEqual(p.sharedCheckMin, 15)
        p.themeMode = "purple"; XCTAssertEqual(p.themeMode, "phone")
        let store = TravelStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("kls-\(UUID().uuidString)"))
        let a = EventEntity(id: "a", date: "2027-01-02", startTime: "09:00", endTime: nil, type: "", title: "A", location: "", address: "", flight: "", confirmation: "", cost: nil, transport: "", notes: "")
        var b = a; b.id = "b"; b.startTime = nil
        store.replaceAll(1, events: [a, b], hotels: [])
        XCTAssertEqual(store.events(1).map { $0.id }, ["b", "a"])
        store.addExpense(ExpenseEntity(date: "2027-01-02", category: "Food", amount: 1, note: "", tripId: 1))
        store.addExpense(ExpenseEntity(date: "2027-01-02", category: "Food", amount: 2, note: "", tripId: 1))
        XCTAssertEqual(store.expenses(1).map { $0.amount }, [2, 1])
        store.deleteTrip(1); XCTAssertTrue(store.events(1).isEmpty); XCTAssertTrue(store.expenses(1).isEmpty)
        XCTAssertEqual(store.span(1), TripSpan(firstDate: nil, lastDate: nil, n: 0))
    }
}
