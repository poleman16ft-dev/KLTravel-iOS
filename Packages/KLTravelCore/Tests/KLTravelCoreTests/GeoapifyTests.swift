import XCTest
@testable import KLTravelCore

/// Ports of Android GeoapifyTest + AirportsTest (5.17.0 / 5.17.1).
final class GeoapifyTests: XCTestCase {
    let key = "cc0000000000000000000000000000ff"
    func env(_ http: FakeTransport) -> AppEnv {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("klt-\(UUID().uuidString)")
        return AppEnv(prefs: Prefs(MemoryPrefStorage()), store: TravelStore(dir: dir), http: http, filesDir: dir, bundleId: "com.kl.travel")
    }

    func testKeysAreToldApart() {
        XCTAssertTrue(Geoapify.isKey(key)); XCTAssertTrue(Geoapify.isKey(" \(key) "))
        XCTAssertFalse(Geoapify.isKey("AIzaSyA1b2C3d4E5f6G7h8I9j0KlMnOpQrStUvW")); XCTAssertFalse(Geoapify.isKey(nil))
        XCTAssertTrue(MapsKey.isWellFormed(key))
    }

    func testRouteUrlNeverAsksForApproximatedTraffic() {
        let a = LatLng(33.9, -98.5), b = LatLng(32.9, -97.0)
        XCTAssertTrue(Geoapify.routeUrl(key, a, b, .DRIVE).contains("mode=drive&apiKey="))
        XCTAssertTrue(Geoapify.routeUrl(key, a, b, .TRANSIT).contains("mode=approximated_transit"))
        XCTAssertTrue(Geoapify.routeUrl(key, a, b, .WALK).contains("mode=walk"))
    }

    func testParseSearchAndRoute() throws {
        let hits = Geoapify.parseSearch(#"{"results":[{"name":"Harry Reid International Airport","formatted":"5757 Wayne Newton Blvd, Las Vegas, NV 89119, United States of America","lat":36.08,"lon":-115.15,"place_id":"x","category":"airport"},{"formatted":"no coords"}]}"#)
        XCTAssertEqual(hits.count, 1); XCTAssertEqual(hits[0].address, "5757 Wayne Newton Blvd, Las Vegas, NV 89119")
        let r = try Geoapify.parseRoute(#"{"features":[{"properties":{"time":7080.4,"distance":194000},"geometry":{"coordinates":[[[-98.5,33.9],[-97.0,32.9]]]}}]}"#)
        XCTAssertEqual(r.durationSec, 7080); XCTAssertEqual(r.distanceMeters, 194000); XCTAssertEqual(r.start, LatLng(33.9, -98.5)); XCTAssertEqual(r.trafficDelayMin, 0)
        XCTAssertThrowsError(try Geoapify.parseRoute(#"{"features":[]}"#))
    }

    func testPicksTheAirportNotTheFirstMatch() {
        func hit(_ n: String, _ a: String) -> Geoapify.Hit { Geoapify.Hit(name: n, address: a, lat: 0, lng: 0, id: "", category: "") }
        XCTAssertEqual(Geoapify.pickAirport([hit("TPE", "Tursunzoda Street 25, Dushanbe"), hit("Taiwan Taoyuan International Airport", "Taoyuan")])?.name, "Taiwan Taoyuan International Airport")
        XCTAssertNil(Geoapify.pickAirport([]))
    }

    func testAirportTable() {
        XCTAssertGreaterThan(Airports.size, 3500)
        XCTAssertEqual(Airports.find("LAS")?.name, "Harry Reid International Airport")
        XCTAssertEqual(Airports.find("dfw")!.lat, 32.8968, accuracy: 0.01)
        for c in ["SPS", "DAL", "TPE", "MNL", "CEB", "HND", "NRT", "MPH"] { XCTAssertNotNil(Airports.find(c), c) }
        XCTAssertEqual(Airports.inText("DFW")?.code, "DFW"); XCTAssertEqual(Airports.inText("(TPE)")?.code, "TPE")
        XCTAssertEqual(Airports.inText("LAS airport")?.code, "LAS"); XCTAssertEqual(Airports.inText("dfw Airport")?.code, "DFW")
        XCTAssertEqual(Airports.inText("Taiwan Taoyuan International Airport (TPE)")?.code, "TPE")
        XCTAssertNil(Airports.inText("Harry Reid International Airport")); XCTAssertNil(Airports.inText("Spa"))
        XCTAssertNil(Airports.inText("Hilton DFW Lakes, Grapevine")); XCTAssertNil(Airports.inText("123 Main St, Wichita Falls, TX"))
    }

    func testRouteWithGeoapifyKeyUsesTheAirportTableAndNoGoogle() async throws {
        let http = FakeTransport(); let e = env(http); e.prefs.mapsKey = key
        RouteCache.shared.clear()
        http.on("geocode/search", 200, #"{"results":[{"name":"Wichita Falls","formatted":"Wichita Falls, TX","lat":33.91,"lon":-98.49}]}"#)
        http.on("v1/routing", 200, #"{"features":[{"properties":{"time":7080,"distance":194000},"geometry":{"coordinates":[[[-98.49,33.91],[-97.04,32.90]]]}}]}"#)
        let r = try await RoutesClient.compute(e, .address("Wichita Falls, TX"), .address("DFW airport"), .DRIVE, eventStart: nil)
        XCTAssertEqual(r.durationSec, 7080)
        XCTAssertEqual(http.requests.count, 2, "one geocode for the town; DFW comes from the table")
        XCTAssertTrue(http.requests[1].1.contains("32.896"), "routes to the real DFW")
        XCTAssertFalse(http.requests.contains { $0.1.contains("googleapis") || $0.1.contains("traffic") })
        XCTAssertEqual(GoogleUsage.used(e.prefs, .ROUTES), 0)
    }

    func testLoungesSayGeoapifyHasNone() async {
        let http = FakeTransport(); let e = env(http); e.prefs.mapsKey = key
        do { _ = try await LoungeClient.load(e, "DFW", addressHint: "", force: true); XCTFail() }
        catch { XCTAssertEqual(error.localizedDescription, LoungeClient.GEOAPIFY_NO_LOUNGES) }
        XCTAssertTrue(http.requests.isEmpty)
        XCTAssertTrue(LoungeClient.mapsSearchUrl("DFW").hasSuffix("airport%20lounge%20DFW"))
    }

    func testWikiPhotoOnlyWhenTheTitleMatches() {
        let j = #"{"query":{"pages":{"1":{"title":"Harry Reid International Airport","thumbnail":{"source":"https://upload.wikimedia.org/x.jpg"}}}}}"#
        XCTAssertEqual(WikiPhoto.parse(j, "Harry Reid International Airport"), "https://upload.wikimedia.org/x.jpg")
        XCTAssertNil(WikiPhoto.parse(j, "Best Western Plus Wichita Falls"))
    }

    func testPlannerPlacesWithGeoapify() async throws {
        let http = FakeTransport()
        http.on("geocode/search", 200, #"{"results":[{"name":"Hotel Okura","formatted":"Tokyo, Japan","lat":35.6,"lon":139.7,"category":"accommodation.hotel"}]}"#)
        let r = try await PlacesClient(http, apiKey: key).search("Hotel Okura Tokyo")
        XCTAssertEqual(r.first?.name, "Hotel Okura"); XCTAssertEqual(r.first?.types, ["accommodation.hotel"])
    }
}
