import XCTest
@testable import KLTravelCore

/// Port of SheetParserTest.kt.
final class SheetParserTests: XCTestCase {
    private func check(_ events: String, _ hotels: String) throws {
        var warn: [String] = []
        let ev = try SheetParser.parseEvents(Res.csv(events), &warn)
        let ht = try SheetParser.parseHotels(Res.csv(hotels), &warn)
        XCTAssertEqual([], warn)
        XCTAssertEqual(108, ev.count)
        XCTAssertEqual(8, ht.count)
        XCTAssertEqual(3711.60, ev.reduce(0) { $0 + ($1.cost ?? 0) }, accuracy: 0.01)
        XCTAssertEqual(200.12, ht.reduce(0) { $0 + ($1.cost ?? 0) }, accuracy: 0.01)
        XCTAssertEqual(ev.count, Set(ev.map { $0.id }).count)
        let flights = ev.filter { $0.flight.isNotBlank }
        XCTAssertEqual(["PR2678", "DG6887", "PR2359", "PR2044"], flights.map { $0.flight })
        XCTAssertEqual("OJHWVM", flights[1].confirmation)
        XCTAssertEqual("15:20", flights[0].endTime)
        XCTAssertEqual("14:15", flights[0].startTime)
        XCTAssertEqual("2027-02-25", ev[0].date); XCTAssertEqual("14:00", ev[0].startTime)
        XCTAssertEqual("2027-03-01", ht[0].checkOutDate); XCTAssertEqual("12:00", ht[0].checkOutTime)
        XCTAssertNil(ht[2].checkInTime)
        XCTAssertNil(ht[2].cost)
        let items = TripBuilder.build(ev, ht)
        XCTAssertEqual(items.stableSorted { $0.sortKey < $1.sortKey }, items)
        XCTAssertEqual(["Sweet Home Boutique", "Holiday Inn Cebu City", "AC Hotel by Marriott Manila"], items.filter { $0.kind == .HOTEL_IN }.map { $0.location })
        XCTAssertEqual([], items.filter { $0.kind == .HOTEL_OUT }.map { $0.location })
        XCTAssertEqual(108 + 3, items.count)
    }

    func testParsesIsoStyleSheet() throws { try check("events_iso.csv", "hotels_iso.csv") }
    func testParsesUsStyleSheet() throws { try check("events_us.csv", "hotels_us.csv") }

    func testDateAndTimeFormats() {
        XCTAssertEqual(d(2027, 2, 25), SheetParser.parseDate("Feb 25, 2027"))
        XCTAssertEqual(d(2027, 2, 25), SheetParser.parseDate("2/25/2027"))
        XCTAssertEqual(d(2027, 2, 25), SheetParser.parseDate("2027-02-25"))
        XCTAssertNil(SheetParser.parseDate("soon"))
        XCTAssertEqual(LocalTime(14, 0), SheetParser.parseTime("2:00 PM"))
        XCTAssertEqual(LocalTime(14, 0), SheetParser.parseTime("2:00 pm"))
        XCTAssertEqual(LocalTime(14, 0), SheetParser.parseTime("14:00:00"))
        XCTAssertEqual(LocalTime(9, 0), SheetParser.parseTime("9 AM"))
        XCTAssertEqual(LocalTime(0, 5), SheetParser.parseTime("12:05 AM"))
        XCTAssertNil(SheetParser.parseTime(""))
        // extra: serial numbers and typed times
        XCTAssertEqual(d(2026, 11, 26), SheetParser.parseDate("46352"))
        XCTAssertEqual(LocalTime(18, 0), SheetParser.parseTime("0.75"))
        XCTAssertEqual(LocalTime(8, 15), SheetParser.parseTime("815am"))
        XCTAssertEqual(LocalTime(17, 15), SheetParser.parseTime("1715"))
    }

    func testCsvQuotesAndNewlines() {
        let rows = Csv.parse("a,b\r\n\"x, y\",\"he said \"\"hi\"\"\nline2\"\r\n")
        XCTAssertEqual(["x, y", "he said \"hi\"\nline2"], rows[1])
    }

    func testTransportHints() {
        XCTAssertEqual(.RIDESHARE, TravelMode.hint("Grab/taxi"))
        XCTAssertEqual(.WALK, TravelMode.hint("Walk"))
        XCTAssertEqual(.DRIVE, TravelMode.hint("Van"))
        XCTAssertNil(TravelMode.hint("Boat"))
        XCTAssertNil(TravelMode.hint(""))
    }

    func testPolylineDecode() {
        let pts = Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(3, pts.count)
        XCTAssertEqual(38.5, pts[0].latitude, accuracy: 1e-5); XCTAssertEqual(-120.2, pts[0].longitude, accuracy: 1e-5)
        XCTAssertEqual(43.252, pts[2].latitude, accuracy: 1e-5); XCTAssertEqual(-126.453, pts[2].longitude, accuracy: 1e-5)
    }

    func testParsesSheetWithEmailDetails() throws {
        var warn: [String] = []
        let ev = try SheetParser.parseEvents(Res.csv("events_v2.csv"), &warn)
        let ht = try SheetParser.parseHotels(Res.csv("hotels_v2.csv"), &warn)
        XCTAssertEqual([], warn)
        XCTAssertEqual(113, ev.count)
        XCTAssertEqual(10, ht.count)
        var flights: [String: String] = [:]
        for e in ev where e.flight.isNotBlank { flights[e.flight] = e.confirmation }
        XCTAssertEqual("Y8P6AV", flights["PR2678"]); XCTAssertEqual("PLBJ3D", flights["DG6559"])
        XCTAssertEqual("OJHWVM", flights["DG6887"]); XCTAssertEqual("Y9MIKV", flights["PR2359"])
        XCTAssertEqual("Y9WH9F", flights["PR2046"]); XCTAssertEqual("C2PWL6", flights["PR431"])
        XCTAssertNil(flights["PR2044"])
        XCTAssertEqual("BR49", ev.first!.flight); XCTAssertEqual("2027-02-21", ev.first!.date)
        XCTAssertEqual("12599SG298237", ht[ht.count - 2].confirmation); XCTAssertEqual("K2E7Y1", ht.last!.confirmation)
        XCTAssertEqual("+886223115151", ht.last!.phone.filter { $0.isNumber || $0 == "+" })
        XCTAssertEqual(981.38, ht.first!.cost!, accuracy: 0.001)
        let items = TripBuilder.build(ev, ht)
        XCTAssertEqual(items.stableSorted { $0.sortKey < $1.sortKey }, items)
        XCTAssertTrue(items.contains { $0.kind == .HOTEL_IN && $0.location.hasPrefix("The Strings") })
    }

    func testBadDateWarningIsLabeledApproximateOnlyWhenFromTheGvizFallback() throws {
        let rows = [["Date", "Title"], ["", "Tokyo sky tree"]]
        var exact: [String] = []
        _ = try SheetParser.parseEvents(rows, &exact)
        XCTAssertEqual(["Events row 2 skipped: bad date \"\""], exact)
        var approx: [String] = []
        _ = try SheetParser.parseEvents(rows, &approx, approxRows: true)
        XCTAssertEqual(["Events row 2 (row number approximate -- synced via the fallback export, which renumbers rows) skipped: bad date \"\""], approx)
    }

    func testParsesTabGidsFromEditPage() {
        let html = #"x,[21350203,"[1,0,\"759455535\",[{\"1\":[[0,0,\"Hotels\"],[{}]]}]]"],[21350203,"[1,0,\"0\",[{\"1\":[[0,0,\"Events\"],[{}]]}]]"]"#
        XCTAssertEqual(["Hotels": "759455535", "Events": "0"], SheetLinks.parseGids(html))
        XCTAssertEqual([:], SheetLinks.parseGids("<html>no sheets here</html>"))
    }

    /// Ids must match the Android app so shared trips and "Didn't do it" line up across phones.
    func testIdsMatchAndroid() {
        XCTAssertEqual("hello".javaHashCode, 99162322)
        XCTAssertEqual("e" + "2026-11-26|09:30|Park car".javaHashHex, "e" + String(UInt32(bitPattern: "2026-11-26|09:30|Park car".javaHashCode), radix: 16))
        XCTAssertEqual("ffffffff", String(UInt32(bitPattern: Int32(-1)), radix: 16))
    }
}
