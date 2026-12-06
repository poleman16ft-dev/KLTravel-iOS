import Foundation
import XCTest
@testable import KLTravelCore

/// Ports of ReceiptParserTest, CheckNumberNotTotalTest, TripShareTest (logic), TripsTest, ChangelogTest,
/// WebLinkTest (link), CardLayoutTest, ClaudeSetupTest (parsing), GroupTest (sheet rows) and more.
final class ReceiptParserTests: XCTestCase {
    func testAmounts() {
        XCTAssertEqual(ReceiptParser.toAmount("1,250.00"), 1250.0)
        XCTAssertEqual(ReceiptParser.toAmount("1.250,50"), 1250.5)
        XCTAssertEqual(ReceiptParser.toAmount("3,480"), 3480.0)
        XCTAssertEqual(ReceiptParser.toAmount("12.50"), 12.5)
        XCTAssertEqual(ReceiptParser.toAmount("45"), 45.0)
    }

    func testPhilippineRestaurant() {
        let r = ReceiptParser.parse("""
            JOLLIBEE ANGELES
            SM CITY CLARK
            TEL 045-123-4567
            03/01/2027 12:41 PM
            1 Chickenjoy 99.00
            1 Peach Mango Pie 45.00
            SUBTOTAL 144.00
            VAT 12% 15.43
            TOTAL ₱ 144.00
            CASH 200.00
            CHANGE 56.00
            """)
        XCTAssertEqual(r.merchant, "Jollibee Angeles")
        XCTAssertEqual(r.total, 144.0)
        XCTAssertEqual(r.currency, "PHP")
        XCTAssertEqual(r.category, "Food")
        XCTAssertEqual(r.date, d(2027, 1, 3))
    }

    func testUsdReceiptMonthFirst() {
        let r = ReceiptParser.parse("Blue Bottle Coffee\n3/5/2027\nLatte 5.50\nSubtotal 5.50\nTax 0.45\nTotal Due\n$5.95\nVisa 5.95")
        XCTAssertEqual(r.total, 5.95); XCTAssertEqual(r.currency, "USD"); XCTAssertEqual(r.date, d(2027, 3, 5)); XCTAssertEqual(r.category, "Food")
    }

    func testJapaneseYenNoDecimals() {
        let r = ReceiptParser.parse("ファミリーマート\nFamilyMart Shinjuku\n2027-02-26\nTOTAL ¥3,480\n")
        XCTAssertEqual(r.total, 3480.0); XCTAssertEqual(r.currency, "JPY"); XCTAssertEqual(r.date, d(2027, 2, 26))
    }

    func testNamedMonthDatesAndHotel() {
        let r = ReceiptParser.parse("VALENTINE HOTEL\nAngeles City\nCheck-out 28 Feb 2027\nRoom charge 2,100.00\nGrand Total PHP 2,352.00")
        XCTAssertEqual(r.merchant, "Valentine Hotel"); XCTAssertEqual(r.date, d(2027, 2, 28)); XCTAssertEqual(r.total, 2352.0)
        XCTAssertEqual(r.category, "Lodging"); XCTAssertEqual(r.currency, "PHP")
        XCTAssertEqual(ReceiptParser.parse("March 5, 2027").date, d(2027, 3, 5))
    }

    func testUnreadableGivesEmptyResult() {
        let r = ReceiptParser.parse("")
        XCTAssertEqual(r.merchant, ""); XCTAssertNil(r.total); XCTAssertNil(r.date); XCTAssertEqual(r.currency, ""); XCTAssertEqual(r.category, "Other")
    }

    func testMaskedCardNumberAfterTotal() {
        let r = ReceiptParser.parse("Beach Bar\n03/01/2027\nMai Tai 12.00\nFries 6.00\nSubtotal 18.00\nTax 1.50\nTotal\nVISA ************1234\n19.50\nApproved")
        XCTAssertEqual(r.total, 19.5)
        XCTAssertEqual(ReceiptParser.parse("Beach Bar\n03/01/2027\nTotal 19.50\nAmount charged to card ending 1234").total, 19.5)
        for line in ["VISA ************1234", "Card ending 1234", "Card No: **** **** **** 1234", "MASTERCARD XXXX1234", "Account ending in 1234", "Last 4: 1234"] {
            XCTAssertNil(ReceiptParser.total(["Total", line]), line)
        }
    }

    // CheckNumberNotTotalTest
    let columns = """
        Thank You For Choosing
        11/26/26
        20:38
        Luchini Italian
        MGM GRAND
        (702)891-1111
        CHECK:
        TABLE:
        CASHIER:
        NAME:
        ROOM NUMBER:11503
        AMOUNT:
        TOTAL:
        3861329
        15
        ARTURO V.
        MGM Room
        Oliver, Luis
        214.58
        214.58
        GRATUITY
        TOTAL
        ROOM NUMBER
        HOTEL
        SIGNATURE
        $ 40.00
        $ 254.58
        11503
        MGM Grand
        *****GRATUITY/TIP Not Included*****
        This tip/gratuity guide is provided for
        your convenience.
        18%-35.64
        20%-39.60
        22%-43.56
        """

    func testColumnOcrTakesTheMoneyNotTheCheckNumber() {
        let r = ReceiptParser.parse(columns)
        XCTAssertEqual(r.total, 254.58)
        XCTAssertEqual(r.merchant, "Luchini Italian")
        XCTAssertEqual(r.date, d(2026, 11, 26))
        XCTAssertEqual(r.currency, "USD")
        XCTAssertEqual(r.category, "Food")
        let noHand = columns.lines.filter { !$0.contains("254.58") && !$0.contains("40.00") }.joined(separator: "\n")
        XCTAssertEqual(ReceiptParser.parse(noHand).total, 214.58)
    }

    func testLineByLineAndYenAndFolio() {
        let r = ReceiptParser.parse("11/26/26 20:38\nLuchini Italian\nMGM GRAND\nCHECK: 3861329\nTABLE: 15\nROOM NUMBER:11503\nAMOUNT: 214.58\nTOTAL: 214.58\nGRATUITY $ 40.00\nTOTAL $ 254.58\nROOM NUMBER 11503\nHOTEL MGM Grand")
        XCTAssertEqual(r.total, 254.58); XCTAssertEqual(r.category, "Food")
        let y = ReceiptParser.parse("Ichiran Shibuya\n2027/02/24\nOrder 1182\nRamen ¥1,180\nTotal\n¥2,360")
        XCTAssertEqual(y.total, 2360.0); XCTAssertEqual(y.currency, "JPY")
        XCTAssertEqual(ReceiptParser.parse("MGM Grand Hotel\nRoom charge\nRoom 11503\nTotal 412.80").category, "Lodging")
    }

    let speakeasy = """
        11/26/26
        21:29
        Luchini- Speakeasy
        MGM GRAND
        (702)891-1111
        CHECK:
        TABLE:
        CASHIER:
        NAME:
        NUMBER:
        EXPIRE:
        AUTH:
        AMOUNT:
        TOTAL:
        3853948
        306
        Steve
        Visa EMV
        CARDHOLDER/VISA
        XXXXXXXXXXXX2403
        XX/XX
        08350I
        50.94
        50.94
        GRATUITY:
        TOTAL:
        15.00
        65.94
        I agree to pay above total
        amount according to my card
        issuer agreement.
        """

    func testTheTipIsNeverTheTotal() {
        XCTAssertEqual(ReceiptParser.parse(speakeasy).total, 65.94)
        XCTAssertEqual(ReceiptParser.parse(speakeasy.lines.filter { $0.trimmed != "65.94" }.joined(separator: "\n")).total, 50.94)
        XCTAssertEqual(ReceiptParser.parse(speakeasy.lines.filter { $0.trimmed != "65.94" && $0.trimmed != "15.00" }.joined(separator: "\n")).total, 50.94)
        XCTAssertEqual(ReceiptParser.parse("Luchini- Speakeasy\n11/26/26\nCHECK: 3853948\nTABLE: 306\nAMOUNT: 50.94\nTOTAL: 50.94\nGRATUITY: 15.00\nTOTAL:\nSIGNATURE").total!, 65.94, accuracy: 0.001)
        XCTAssertEqual(ReceiptParser.parse("Luchini- Speakeasy\nAMOUNT: 50.94\nTOTAL: 50.94\nGRATUITY: 15.00\nTOTAL: 65.94").total, 65.94)
        XCTAssertEqual(ReceiptParser.parse("JOLLIBEE\n1 Chickenjoy 99.00\n1 Pie 45.00\nTOTAL ₱ 144.00\nCASH 200.00\nCHANGE 56.00").total, 144.0)
    }
}

final class TripShareTests: XCTestCase {
    let ev = EventEntity(id: "t3_e1a", date: "2026-12-04", startTime: "08:15", endTime: "10:40", type: "Flight", title: "AA 1234 DFW-LAS", location: "DFW",
                         address: "DFW Airport", flight: "AA1234", confirmation: "ABC123", cost: 166.9, transport: "", notes: "Window, bring snacks",
                         seat: "12A", aircraft: "A321", cabin: "Main", tripId: 3)
    let dinner = EventEntity(id: "t3_e2b", date: "2026-12-04", startTime: "19:30", endTime: nil, type: "Dinner", title: "Dinner at Carbone", location: "Carbone",
                             address: "3770 Las Vegas Blvd S", flight: "", confirmation: "R-778", cost: nil, transport: "Uber", notes: "", tripId: 3)
    let hotel = HotelEntity(id: "t3_h9", name: "Aria", address: "3730 Las Vegas Blvd S", checkInDate: "2026-12-04", checkInTime: "15:00", checkOutDate: "2026-12-07",
                            checkOutTime: "11:00", confirmation: "HX55", phone: "702-590-7111", cost: 612.5, notes: "King bed", tripId: 3, website: "https://aria.mgmresorts.com")
    let sheet = "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789/edit"

    func testEveryDetailSurvivesTheTrip() throws {
        let p = try TripShare.decode(TripShare.encode(name: "Vegas", sheetUrl: sheet, events: [ev, dinner], hotels: [hotel], appVersion: "3.9.0"))
        XCTAssertEqual(p.name, "Vegas"); XCTAssertEqual(p.sheetUrl, sheet)
        var e1 = ev; e1.id = "e1a"; e1.tripId = 1; var e2 = dinner; e2.id = "e2b"; e2.tripId = 1
        var h = hotel; h.id = "h9"; h.tripId = 1
        XCTAssertEqual(p.events, [e1, e2]); XCTAssertEqual(p.hotels, [h])
        XCTAssertEqual(p.summary, "2 events, 1 stay")
    }

    func testOtherFilesAreRefused() {
        func msg(_ s: String) -> String? { do { _ = try TripShare.decode(s); return nil } catch { return (error as? KLError)?.message } }
        XCTAssertEqual(msg("{\"app\":\"KLTravel\",\"format\":1}"), "That isn't a shared KL Travel trip.")
        XCTAssertEqual(msg("hello"), "That isn't a shared KL Travel trip.")
        let newer = TripShare.encode(name: "X", sheetUrl: "", events: [ev], hotels: [], appVersion: "9").replacingOccurrences(of: "\"format\" : 1", with: "\"format\" : 99")
        XCTAssertTrue(msg(newer)?.contains("newer") == true, newer)
        XCTAssertEqual(msg(TripShare.encode(name: "X", sheetUrl: "", events: [], hotels: [], appVersion: "9")), "That shared trip is empty.")
    }

    func testAndroidFileIsReadable() throws {
        // A .kltrip written by the Android app (org.json, no pretty printing).
        let android = "{\"app\":\"KLTravelTrip\",\"format\":1,\"appVersion\":\"5.15.0\",\"name\":\"Vegas\",\"sheetUrl\":\"\",\"from\":\"Luis\",\"modes\":{\"e1a\":\"DRIVE\",\"x\":\"BOAT\"}," +
            "\"events\":[{\"id\":\"e1a\",\"date\":\"2026-12-04\",\"start\":\"08:15\",\"end\":null,\"type\":\"Flight\",\"title\":\"AA 1\",\"cost\":166.9,\"status\":\"skipped\"}],\"hotels\":[]}"
        let p = try TripShare.decode(android)
        XCTAssertEqual(p.from, "Luis"); XCTAssertEqual(p.modes, ["e1a": "DRIVE"])
        XCTAssertEqual(p.events.single.cost, 166.9); XCTAssertNil(p.events.single.endTime); XCTAssertEqual(p.events.single.status, "Skipped")
    }

    func testFileNameAndIds() {
        XCTAssertEqual(TripShare.fileName("Alfredo's Wedding"), "Alfredos Wedding.kltrip")
        XCTAssertEqual(TripShare.fileName("???"), "Trip.kltrip")
        XCTAssertEqual(TripShare.rawId("t12_e1a"), "e1a"); XCTAssertEqual(TripShare.rawId("e1a"), "e1a")
    }

    func testOnlyRealChangesCount() {
        XCTAssertFalse(Trips.changed([ev, dinner], [dinner, ev], [hotel], [hotel]))
        var moved = ev; moved.startTime = "09:00"
        XCTAssertTrue(Trips.changed([ev], [moved], [hotel], [hotel]))
        XCTAssertTrue(Trips.changed([ev], [ev], [hotel], []))
    }
}

extension Array { var single: Element { XCTAssertEqual(count, 1, "expected exactly one"); return self[0] } }

final class SmallHelperTests: XCTestCase {
    func testTrips() {
        let l = [Trip(id: 1, name: "Philippines 2027", sheetUrl: "https://docs.google.com/spreadsheets/d/abc/edit", lastSync: 123), Trip(id: 2, name: "Japan", sheetUrl: "", lastSync: 0)]
        XCTAssertEqual(Trips.decode(Trips.encode(l)), l)
        XCTAssertEqual(Trips.nextId([]), 1)
        XCTAssertEqual(Trips.nextId([Trip(id: 2, name: "a", sheetUrl: ""), Trip(id: 5, name: "b", sheetUrl: "")]), 6)
        XCTAssertEqual(Trips.scopedId(Trips.LEGACY_ID, "e1a2b"), "e1a2b")
        XCTAssertEqual(Trips.scopedId(2, "e1a2b"), "t2_e1a2b")
        let t = Trips.legacy(" https://docs.google.com/spreadsheets/d/abc/edit ", 55).single
        XCTAssertEqual(t.id, Trips.LEGACY_ID); XCTAssertEqual(t.name, "My trip"); XCTAssertEqual(t.lastSync, 55)
        XCTAssertTrue(Trips.legacy("  ", 0).isEmpty)
        let existing = [Trip(id: 1, name: "A", sheetUrl: "")]
        XCTAssertEqual(Trips.cleanName("   ", existing), "Trip 2")
        XCTAssertEqual(Trips.cleanName(" Paris ", existing), "Paris")
        XCTAssertEqual(Trips.cleanName(String(repeating: "x", count: 80), existing).count, 40)
    }

    func testChangelog() {
        let sample = "# KL Travel changelog\n\nEvery change gets a new number.\n\n## App 1.2.0 - 2026-01-02\n- First bullet\n- Second bullet\n\n## Template 2.0 - 2026-01-01\n- Template bullet"
        let e = Changelog.parse(sample)
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(e[0], ChangelogEntry(title: "App 1.2.0", date: "2026-01-02", lines: ["First bullet", "Second bullet"]))
        XCTAssertEqual(e[1], ChangelogEntry(title: "Template 2.0", date: "2026-01-01", lines: ["Template bullet"]))
        XCTAssertEqual(Changelog.parse("## Just a title\n- one bullet"), [ChangelogEntry(title: "Just a title", date: "", lines: ["one bullet"])])
        XCTAssertTrue(Changelog.parse("").isEmpty)
    }

    func testWebLink() {
        let id = "1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789"
        XCTAssertEqual(WebLink.url(id, "Vegas & Friends", from: "Luis O."), "https://poleman16ft-dev.github.io/KLTravel/?s=\(id)&t=Vegas%20%26%20Friends&f=Luis%20O.")
        XCTAssertEqual(WebLink.url(id, " ", from: ""), "https://poleman16ft-dev.github.io/KLTravel/?s=\(id)")
        XCTAssertNil(WebLink.url(nil, "Vegas")); XCTAssertNil(WebLink.url("short", "Vegas")); XCTAssertNil(WebLink.url("../../x/aaaaaaaaaaaaaaaaaaaaaa", "Vegas"))
        let m = WebLink.message(WebLink.url(id, "Vegas")!, "Vegas", from: "Luis")
        XCTAssertTrue(m.hasPrefix("Luis shared Vegas with you.")); XCTAssertTrue(m.contains("no app needed")); XCTAssertTrue(m.hasSuffix("?s=\(id)&t=Vegas"))
    }

    func item(location: String = "Gate B7", transport: String = "Drive", address: String = "1 Main St", phone: String = "555-1234", notes: String = "Bring passport") -> TripItem {
        TripItem(id: "x", kind: .EVENT, type: "Activity", title: "t", location: location, address: address, date: d(2027, 3, 1), start: nil, end: nil,
                 flight: "", confirmation: "", phone: phone, cost: nil, transport: transport, notes: notes)
    }

    func testCardLayout() {
        XCTAssertEqual(CardLayout.lines(item(), details: "BR49 · Seat 6K", CardLayout.DEFAULT).map { $0.text }, ["Gate B7 · Drive", "BR49 · Seat 6K"])
        var s = CardLayout.toggle(CardLayout.DEFAULT, CardLayout.DEFAULT.firstIndex { $0.field == .NOTE }!)
        for _ in 0..<5 { s = CardLayout.move(s, s.firstIndex { $0.field == .NOTE }!, -1) }
        XCTAssertEqual(s.first?.field, .NOTE)
        XCTAssertEqual(CardLayout.lines(item(), details: "", s).map { $0.text }, ["Bring passport", "Gate B7 · Drive"])
        XCTAssertEqual(CardLayout.lines(item(), details: "Booking X", CardLayout.move(CardLayout.DEFAULT, 2, -1)).map { $0.text }, ["Gate B7", "Booking X", "Drive"])
        XCTAssertTrue(CardLayout.lines(item(location: "", transport: "", address: "", phone: "", notes: ""), details: "", CardLayout.DEFAULT.map { CardSlot($0.field, true) }).isEmpty)
        XCTAssertTrue(CardLayout.lines(item(), details: "d", CardLayout.DEFAULT.map { CardSlot($0.field, false) }).isEmpty)
        let r = CardLayout.move(CardLayout.toggle(CardLayout.DEFAULT, 5), 5, -3)
        XCTAssertEqual(CardLayout.decode(CardLayout.encode(r)), r)
        XCTAssertEqual(CardLayout.decode(""), CardLayout.DEFAULT); XCTAssertEqual(CardLayout.decode(nil), CardLayout.DEFAULT)
        let partial = CardLayout.decode("NOTE:1,BOGUS:1,NOTE:0")
        XCTAssertEqual(partial[0], CardSlot(.NOTE, true)); XCTAssertEqual(partial.count, CardField.allCases.count)
        XCTAssertEqual(CardLayout.move(CardLayout.DEFAULT, 0, -1), CardLayout.DEFAULT)
        XCTAssertEqual(CardLayout.move(CardLayout.DEFAULT, CardLayout.DEFAULT.count - 1, 1), CardLayout.DEFAULT)
    }

    func testSetupLink() {
        let maps = "AIzaSyA1b2C3d4E5f6G7h8I9j0KlMnOpQrStUvW", flight = "0123456789abcdef0123456789abcdef0123456789abcdef50"
        let sheet = "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789/edit"
        let link = "kltravel://setup?maps=\(maps)&flight=aerodatabox&flightKey=\(flight)&currency=usd&lounges=PRIORITY_PASS,AMEX&trip=Tokyo+%26+Kyoto&sheet=" +
            "https%3A%2F%2Fdocs.google.com%2Fspreadsheets%2Fd%2F1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789%2Fedit"
        let p = SetupLink.parse("All done! Tap this on your phone:\n\n[Set up KL Travel](\(link))\n\n```\n\(link)\n```")!
        XCTAssertEqual(p.mapsKey, maps); XCTAssertEqual(p.flightProvider, "aerodatabox"); XCTAssertEqual(p.flightKey, flight)
        XCTAssertEqual(p.currency, "USD"); XCTAssertEqual(p.lounges, [.PRIORITY_PASS, .AMEX])
        XCTAssertEqual(p.tripName, "Tokyo & Kyoto"); XCTAssertEqual(p.sheetUrl, sheet); XCTAssertTrue(p.skipped.isEmpty)
        let shown = p.lines().joined(separator: "\n")
        XCTAssertFalse(shown.contains(maps) || shown.contains(flight)); XCTAssertTrue(shown.contains("••••\(maps.takeLast(4))"))
        let bad = SetupLink.parse("kltravel://setup?maps=notakey&flight=flightradar&currency=dollars&lounges=AMEX,GOLDCARD,BUSINESS_TICKET&sheet=https://example.com/x&trip=X")!
        XCTAssertNil(bad.mapsKey); XCTAssertNil(bad.currency); XCTAssertNil(bad.sheetUrl); XCTAssertNil(bad.tripName)
        XCTAssertEqual(bad.lounges, [.AMEX]); XCTAssertEqual(bad.skipped.count, 6)
        XCTAssertNil(SetupLink.parse("just some text, no link"))
        XCTAssertTrue(SetupLink.parse("kltravel://setup?nothing=1")!.isEmpty)
    }

    func testGroupRows() {
        let t0 = TripGroup.time("2027-02-23T08:00:00Z")!
        let m = GroupMember(name: "Sabrina", email: "sabrina@gmail.com", method: .TRIP_SHEET, mapsLink: "", lat: 35.658034, lng: 139.701636, accuracyM: 9, battery: 41,
                            updated: t0, pingFrom: "Luis", pingAt: TripGroup.time("2027-02-23T08:05:00Z"), lowBatteryAt: nil)
        var expect = m; expect.row = 2
        XCTAssertEqual(TripGroup.parse([TripGroup.HEADER, TripGroup.row(m)]).single, expect)
        XCTAssertEqual(TripGroup.row(m)[8], "2027-02-23T08:00:00Z")
        let a = TripGroup.parse([["Email", "Name", "Latitude", "Longitude", "Method"], ["a@x.com", "Ann", "1.5", "2.5", "Through the trip sheet"]]).single
        XCTAssertEqual(a.name, "Ann"); XCTAssertEqual(a.lat, 1.5); XCTAssertEqual(a.method, .TRIP_SHEET)
        XCTAssertEqual(GroupMethod.parse(""), .GOOGLE_MAPS)
        XCTAssertTrue(TripGroup.isMapsLink("https://maps.app.goo.gl/AbC123")); XCTAssertFalse(TripGroup.isMapsLink("https://evil.example/maps"))
        XCTAssertEqual(TripGroup.ageText(t0.addingTimeInterval(-300), now: t0), "5 min ago")
        XCTAssertEqual(TripGroup.dest(m), "35.658034,139.701636")
        XCTAssertTrue(TripGroup.needsAnswer(m))
        XCTAssertEqual(TripGroup.batteryText(m, now: t0.addingTimeInterval(3 * 3600)), "41% · 3 h ago")
        XCTAssertEqual(TripGroup.findMapsLink("See my real-time location on Maps: http://maps.app.goo.gl/AbC123."), "https://maps.app.goo.gl/AbC123")
        XCTAssertNil(TripGroup.findMapsLink("no link"))
        var lb = m; lb.lowBatteryAt = t0
        XCTAssertEqual(TripGroup.newLowBattery([lb], told: [:]).count, 1)
        XCTAssertEqual(TripGroup.newLowBattery([lb], told: [lb.key: t0]).count, 0)
    }

    func testExpiryBudgetSplitSummary() {
        let today = d(2027, 1, 1)
        let docs = [VaultDoc(id: "1", label: "Passport", name: "p", mime: "image/jpeg", addedAt: 0, expires: "2027-05-01"),
                    VaultDoc(id: "2", label: "Visa", name: "v", mime: "application/pdf", addedAt: 0, expires: "2026-12-01"),
                    VaultDoc(id: "3", label: "Insurance", name: "i", mime: "application/pdf", addedAt: 0, expires: "2030-01-01")]
        let w = Expiry.check(docs, today: today, tripEnd: d(2027, 2, 1))
        XCTAssertEqual(w.map { $0.level }, [.EXPIRED, .URGENT])
        XCTAssertEqual(w[0].message, "Visa expired on 2026-12-01.")
        XCTAssertTrue(w[1].message.hasPrefix("Passport expires on 2027-05-01, less than 6 months"))

        XCTAssertEqual(Budget.categoryFor("Flight"), "Transport"); XCTAssertEqual(Budget.categoryFor("Dinner"), "Food")
        let ex = [ExpenseEntity(date: "2027-01-02", category: "Food", amount: 30, note: "", paidBy: "Ana"),
                  ExpenseEntity(date: "2027-01-03", category: "Food", amount: 60, note: "", paidBy: "")]
        let bal = Split.balances(ex, ["Luis", "Ana", "Bo"])
        XCTAssertEqual(bal, ["Luis": 30, "Ana": 0, "Bo": -30])
        XCTAssertEqual(Split.settle(bal, order: ["Luis", "Ana", "Bo"]), [Split.Transfer(from: "Bo", to: "Luis", amount: 30)])
        XCTAssertEqual(Split.parseNames(" Luis, ana ,ANA,, Bo"), ["Luis", "ana", "Bo"])
        XCTAssertEqual(Budget.byDay(ex).map { $0.0 }, ["2027-01-03", "2027-01-02"])

        let s = TripSummary.text("Vegas", [item()])
        XCTAssertTrue(s.contains("Mon, Mar 1, 2027\n  All day  t\n      Gate B7, 1 Main St\n      Note: Bring passport"), s)
        XCTAssertEqual(SyncBadge.text(lastSync: nil, now: dt(2027, 1, 1, 12, 0), online: false), "Offline · not synced yet")
        XCTAssertEqual(SyncBadge.text(lastSync: dt(2027, 1, 1, 0, 0), now: dt(2027, 1, 1, 13, 0), online: true), "Last synced 13h ago · tap sync to refresh")
    }

    func testCalendarAndLimits() {
        var i = item(); i.start = dt(2027, 3, 1, 19, 0)
        let ics = CalendarExport.ics("Trip; one", [i], now: Date(timeIntervalSince1970: 0))
        XCTAssertTrue(ics.contains("X-WR-CALNAME:Trip\\; one\r\n"))
        XCTAssertTrue(ics.contains("DTSTART:20270301T190000\r\nDTEND:20270301T200000\r\n"))
        XCTAssertTrue(ics.contains("DTSTAMP:19700101T000000Z"))
        XCTAssertEqual(CalendarExport.fold(String(repeating: "a", count: 80)), String(repeating: "a", count: 75) + "\r\n " + "aaaaa")

        let store = MemoryStore()
        GoogleUsage.setCap(store, .PLACES, 2)
        XCTAssertTrue(GoogleUsage.tryUse(store, .PLACES, month: "2027-01")); XCTAssertTrue(GoogleUsage.tryUse(store, .PLACES, month: "2027-01"))
        XCTAssertFalse(GoogleUsage.tryUse(store, .PLACES, month: "2027-01"))
        XCTAssertEqual(GoogleUsage.used(store, .PLACES, month: "2027-02"), 0)
        XCTAssertEqual(SharedCheck.normalize(20), 15); XCTAssertEqual(SharedCheck.label(360), "Every 6 hours"); XCTAssertEqual(SharedCheck.label(60), "Every hour")
        XCTAssertEqual(RouteThrottle.intervalMin(200), 60)
        let cl = Checklist.withStarter([CheckItem("passport / id", done: true)])
        XCTAssertEqual(cl.count, Checklist.STARTER.count); XCTAssertEqual(Checklist.decode(Checklist.encode(cl)), cl)
    }
}
