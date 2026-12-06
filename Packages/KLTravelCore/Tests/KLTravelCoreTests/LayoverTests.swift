import XCTest
@testable import KLTravelCore

private func flight(_ id: String, _ title: String, _ date: String, _ start: String, _ end: String?, no: String = "BR1", loc: String = "") -> TripItem {
    let dd = LocalDate.parse(date)!
    return TripItem(id: id, kind: .FLIGHT, type: "Flight", title: title, location: loc, address: "", date: dd,
                    start: LocalDateTime.parse("\(date)T\(start)"), end: end.flatMap { LocalDateTime.parse("\(date)T\($0)") },
                    flight: no, confirmation: "", phone: "", cost: nil, transport: "", notes: "")
}

/// Port of LayoverTest.kt (LayoverLogicTest, plus the card wording from LayoverRowTest).
final class LayoverTests: XCTestCase {
    func testRouteReadsArrowsDashesAndGreaterThan() {
        XCTAssertEqual("DFW", Layovers.route("EVA BR49 - DFW > TPE")?.0); XCTAssertEqual("TPE", Layovers.route("EVA BR49 - DFW > TPE")?.1)
        XCTAssertEqual("NRT", Layovers.route("EVA BR184 — TPE → NRT")?.1)
        XCTAssertEqual("CEB", Layovers.route("5J 123 MNL to CEB")?.1)
        XCTAssertNil(Layovers.route("Dinner with family"))
    }
    func testSameDayConnectionGivesMinutes() {
        let a = flight("a", "BR49 - DFW > TPE", "2027-02-20", "10:00", "13:15", no: "BR49")
        let b = flight("b", "BR184 - TPE > NRT", "2027-02-20", "15:30", "20:00", no: "BR184")
        let l = Layovers.find([a, b]).first!
        XCTAssertEqual("TPE", l.airport); XCTAssertEqual(135, l.minutes); XCTAssertEqual("2h 15m", l.durationText()); XCTAssertEqual(.OK, l.level)
    }
    func testLongHaulArrivingNextCalendarDay() {
        XCTAssertEqual(165, Layovers.find([flight("a", "BR1 - LAX > TPE", "2027-02-20", "23:00", "05:30"), flight("b", "BR2 - TPE > MNL", "2027-02-21", "08:15", "10:45")]).first?.minutes)
    }
    func testEastboundArrivalEarlierOnSameDate() {
        XCTAssertEqual(650, Layovers.find([flight("a", "BR1 - TPE > LAX", "2027-02-20", "23:35", "20:10"), flight("b", "BR2 - LAX > DFW", "2027-02-21", "07:00", "12:30")]).first?.minutes)
    }
    func testSixToTwelveHoursIsLongButNotAStay() {
        XCTAssertEqual(.LONG, Layovers.find([flight("a", "BR1 - MNL > TPE", "2027-02-20", "08:00", "10:30"), flight("b", "BR2 - TPE > NRT", "2027-02-20", "19:00", "23:00")]).first?.level)
    }
    func testOvernightLayoverAndLongLevel() {
        let l = Layovers.find([flight("a", "BR1 - MNL > TPE", "2027-02-20", "08:00", "10:30"), flight("b", "BR2 - TPE > NRT", "2027-02-21", "07:00", "11:00")]).first!
        XCTAssertEqual(1230, l.minutes); XCTAssertEqual(.STAY, l.level)
    }
    func testShortConnectionIsFlagged() {
        XCTAssertEqual(.SHORT, Layovers.find([flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15"), flight("b", "BR2 - TPE > NRT", "2027-02-20", "14:00", "18:00")]).first?.level)
    }
    func testDifferentAirportsOrNoEndTimeOrBigGapAreNotLayovers() {
        let a = flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15")
        XCTAssertTrue(Layovers.find([a, flight("b", "BR2 - NRT > ICN", "2027-02-20", "16:00", "18:00")]).isEmpty)
        XCTAssertEqual(.UNKNOWN, Layovers.find([flight("a2", "BR1 - DFW > TPE", "2027-02-20", "10:00", nil), flight("b2", "BR2 - TPE > NRT", "2027-02-20", "16:00", "18:00")]).first?.level)
        XCTAssertTrue(Layovers.find([a, flight("c", "BR9 - TPE > NRT", "2027-02-23", "16:00", "18:00")]).isEmpty)
    }
    func testDepartureFallsBackToLocationCode() {
        XCTAssertEqual(1, Layovers.find([flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15"), flight("b", "Flight to Tokyo", "2027-02-20", "16:00", "20:00", loc: "Taipei Taoyuan (TPE) T2")]).count)
    }
    func testLateFlightMovesTheTimesAndCanMeanMissed() {
        let cache = ["a": "Delayed · +150 min\nNow departs 12:30 (was 10:00) · Arrives 15:45"]
        let l = Layovers.find([flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15"), flight("b", "BR2 - TPE > NRT", "2027-02-20", "15:00", "19:00")]) { cache[$0] }.first!
        XCTAssertTrue(l.live); XCTAssertEqual(-45, l.minutes); XCTAssertEqual(.MISSED, l.level)
    }
    func testLateArrivalPastMidnightRollsToNextDay() {
        let l = Layovers.find([flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "22:30"), flight("b", "BR2 - TPE > NRT", "2027-02-21", "01:30", "05:00")]) { $0 == "a" ? "Delayed\nArrives 00:10" : nil }.first!
        XCTAssertEqual(80, l.minutes)
    }
    func testArrivalCanComeFromNotes() {
        let dd = d(2027, 2, 21)
        var r = Layovers.arrivalFromNotes("Business; arrives Taipei 5:25 AM on Feb 23; Chase Trip 1029128324", dd)
        XCTAssertEqual(LocalTime(5, 25), r?.0); XCTAssertEqual(d(2027, 2, 23), r?.1)
        r = Layovers.arrivalFromNotes("CONFIRMED; depart 1:35 PM, arrive 1:45 PM", dd); XCTAssertEqual(LocalTime(13, 45), r?.0); XCTAssertNil(r?.1)
        r = Layovers.arrivalFromNotes("arrives NAIA Terminal 2 at 3:45 PM", dd); XCTAssertEqual(LocalTime(15, 45), r?.0)
        r = Layovers.arrivalFromNotes("Nonstop; arrive 3:20 PM; total shown for 2", dd); XCTAssertEqual(LocalTime(15, 20), r?.0)
        XCTAssertNil(Layovers.arrivalFromNotes("Business; 2 travelers", dd))
    }
    func testMissingArrivalAsksForItInsteadOfStayingSilent() {
        let a = flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", nil)
        let l = Layovers.find([a, flight("b", "BR2 - TPE > NRT", "2027-02-21", "08:00", "12:00")]).first!
        XCTAssertEqual(.UNKNOWN, l.level); XCTAssertNil(l.arrives)
        XCTAssertTrue(Layovers.find([a, flight("c", "BR9 - TPE > NRT", "2027-02-25", "08:00", "12:00")]).isEmpty)
    }
    func testSameClockThreeDaysApartIsNotAConnection() {
        XCTAssertTrue(Layovers.find([flight("a", "BR1 - MNL > CEB", "2027-03-01", "07:00", "08:30"), flight("b", "BR2 - CEB > NRT", "2027-03-04", "07:30", "12:00")]).isEmpty)
    }

    func testPhilippinesSheetGivesTheTwoTaipeiLayovers() throws {
        let events = """
Date,Start Time,End Time,Type,Title,Location,Address,Flight #,Confirmation #,Cost,Transport,Notes,Seat,Aircraft,Cabin
2027-02-21,11:05 PM,,Flight,EVA BR49 — DFW → TPE,Dallas/Fort Worth (DFW),"Dallas Fort Worth International Airport, Texas, USA",BR49,DQZUUS (Luis) / C2YF3G (Sabrina),,Flight,Business; arrives Taipei 5:25 AM on Feb 23; Chase Trip 1029128324,6K,Boeing 787-9,Business
2027-02-23,7:55 AM,12:00 PM,Flight,EVA BR184 — TPE → NRT,Taipei Taoyuan (TPE) T2,"Taiwan Taoyuan International Airport Terminal 2, Taiwan",BR184,DQZUUS (Luis) / C2YF3G (Sabrina),,Flight,Business; arrives Tokyo Narita 12:00 PM,3K,Boeing 787-10,Business
2027-02-25,9:20 AM,1:40 PM,Flight,PAL PR431 — NRT → MNL,Tokyo Narita (NRT),"Narita International Airport, Japan",PR431,C2PWL6,,Flight,Business; 2 travelers; arrives Manila 1:40 PM,,Airbus A321,Business
2027-03-01,2:15 PM,3:20 PM,Flight,PAL PR2678 — CRK → USU,Clark Intl (CRK),"Clark International Airport, Angeles City, Pampanga, Philippines",PR2678,Y8P6AV,$138.60,Flight,Nonstop; arrive 3:20 PM,Luis 3C / Sabrina 3D,De Havilland Dash 8,Economy
2027-03-05,1:05 PM,1:45 PM,Flight,Cebgo DG6559 — USU → ENI,Busuanga (USU),"Francisco B. Reyes Airport, Busuanga, Palawan, Philippines",DG6559,PLBJ3D,,Flight,CONFIRMED; arrives El Nido 1:45 PM,Luis 1C / Sabrina 1D,,Economy
2027-03-09,1:35 PM,3:20 PM,Flight,Cebgo DG6887 — ENI → TAG,El Nido Airport (ENI),"El Nido Airport, El Nido, Palawan, Philippines",DG6887,OJHWVM,$80.00,Flight,depart 1:35 PM; arrive 3:20 PM,Luis 2A / Sabrina 2B,,Economy
2027-03-15,11:00 AM,12:00 PM,Flight,PAL PR2359 — CEB → MPH,Mactan-Cebu Intl (CEB),"Mactan-Cebu International Airport, Lapu-Lapu City, Cebu, Philippines",PR2359,Y9MIKV,$100.00,Flight,departs 11:00 AM; arrives 12:00 PM,Luis 31A / Sabrina 31B,Airbus A320,Economy
2027-03-17,2:40 PM,3:45 PM,Flight,PAL PR2046 — MPH → MNL,Caticlan (MPH),"Godofredo P. Ramos Airport, Caticlan, Malay, Aklan, Philippines",PR2046,Y9WH9F,$70.00,Flight,arrives NAIA Terminal 2 at 3:45 PM,Luis 31B / Sabrina 31A,Airbus A320,Economy
2027-03-20,6:50 PM,9:20 PM,Flight,EVA BR278 — MNL → TPE,Manila NAIA (MNL),"Ninoy Aquino International Airport, Manila, Philippines",BR278,DQZUUS (Luis) / C2YF3G (Sabrina),,Flight,Business; arrives Taipei 9:20 PM; overnight at Caesar Park Taipei,10K,Airbus A330-300,Business
2027-03-21,7:45 PM,8:15 PM,Flight,EVA BR50 — TPE → DFW,Taipei Taoyuan (TPE) T2,"Taiwan Taoyuan International Airport Terminal 2, Taiwan",BR50,DQZUUS (Luis) / C2YF3G (Sabrina),,Flight,Business; arrives Dallas 8:15 PM,2K,Boeing 787-9,Business
"""
        let hotels = """
Lodging Name,Address,Check-In Date,Check-In Time,Check-Out Date,Check-Out Time,Confirmation #,Phone,Cost,Notes
Caesar Park Taipei,"Caesar Park Taipei, Taipei City 100, Taiwan",2027-03-20,,2027-03-21,,K2E7Y1,,,Guests: 2; 1 night
The Strings by InterContinental Tokyo,"The Strings by InterContinental Tokyo, 26-1 Konan, Minato City, Tokyo",2027-02-23,3:00 PM,2027-02-25,11:00 AM,X1,,,Guests: 2
"""
        var warn: [String] = []
        let items = TripBuilder.build(try SheetParser.parseEvents(Csv.parse(events), &warn), try SheetParser.parseHotels(Csv.parse(hotels), &warn))
        let found = Layovers.find(items)
        XCTAssertEqual(["BR49>BR184", "BR278>BR50"], found.map { $0.from.flight + ">" + $0.to.flight })
        let caesarIn = items.first { $0.kind == .HOTEL_IN && $0.title.contains("Caesar") }!
        XCTAssertEqual(dt(2027, 3, 20, 22, 30), caesarIn.start)
        let sorted = items.stableSorted { $0.sortKey < $1.sortKey }.map { $0.title }
        XCTAssertLessThan(sorted.firstIndex(of: "EVA BR278 — MNL → TPE")!, sorted.firstIndex(of: caesarIn.title)!)
        XCTAssertEqual(dt(2027, 2, 23, 15, 0), items.first { $0.kind == .HOTEL_IN && $0.title.contains("Strings") }!.start)
        XCTAssertEqual(dt(2027, 3, 3, 15, 0), TripBuilder.lateCheckIn(items, d(2027, 3, 3)))
        XCTAssertEqual(dt(2027, 2, 23, 15, 0), TripBuilder.lateCheckIn(items, d(2027, 2, 23)))
        XCTAssertEqual(150, found[0].minutes); XCTAssertEqual(.OK, found[0].level); XCTAssertFalse(found[0].hotel)
        XCTAssertEqual("2h 30m", found[0].durationText())
        XCTAssertEqual(1345, found[1].minutes); XCTAssertEqual(.STAY, found[1].level); XCTAssertTrue(found[1].hotel)
    }

    func testRowsPutTheLayoverJustBeforeTheNextFlight() {
        let a = flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15"), b = flight("b", "BR2 - TPE > NRT", "2027-02-20", "15:30", "20:00")
        XCTAssertEqual(["Header", "Entry", "Connection", "Entry"], buildRows([a, b], Layovers.find([a, b])).map { $0.kindName })
        XCTAssertFalse(buildRows([b], Layovers.find([a, b])).contains { $0.kindName == "Connection" })
    }
    func testCollapsedDayKeepsItsHeaderButDropsItsEntriesAndConnections() {
        let a = flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15"), b = flight("b", "BR2 - TPE > NRT", "2027-02-20", "15:30", "20:00")
        let c = flight("c", "BR3 - NRT > MNL", "2027-02-21", "08:00", "11:00")
        let lay = Layovers.find([a, b])
        XCTAssertEqual(["Header", "Entry", "Connection", "Entry", "Header", "Entry"], buildRows([a, b, c], lay).map { $0.kindName })
        let collapsed = buildRows([a, b, c], lay, collapsed: [d(2027, 2, 20)])
        XCTAssertEqual(["Header", "Header", "Entry"], collapsed.map { $0.kindName })
        XCTAssertEqual(Row.header(d(2027, 2, 20)), collapsed[0]); XCTAssertEqual(Row.header(d(2027, 2, 21)), collapsed[1])
        if case .entry(let i) = collapsed[2] { XCTAssertEqual("c", i.id) } else { XCTFail() }
        XCTAssertEqual(["Header", "Header"], buildRows([a, b, c], lay, collapsed: [d(2027, 2, 20), d(2027, 2, 21)]).map { $0.kindName })
    }

    // LayoverRowTest's wording, checked on the text the card shows.
    func testCardShowsTheAirportTimeAndWarning() {
        let l = Layovers.find([flight("a", "BR1 - DFW > TPE", "2027-02-20", "10:00", "13:15", no: "BR49"), flight("b", "BR2 - TPE > NRT", "2027-02-20", "14:00", "18:00", no: "BR184")]).first!
        XCTAssertEqual("Layover in TPE: 45m", l.headText)
        XCTAssertTrue(l.noteText.contains("Short connection"))
        XCTAssertTrue(l.timesText.contains("BR184 leaves 2:00 PM"))
    }
    func testStopoverAndMissingArrivalCardsSayWhatTheyMean() {
        let stay = Layovers.find([flight("a", "BR278 - MNL > TPE", "2027-03-20", "18:50", "21:20", no: "BR278"), flight("b", "BR50 - TPE > DFW", "2027-03-21", "19:45", "20:15", no: "BR50")]).first!
        XCTAssertEqual("Stopover in TPE: 22h 25m", stay.headText)
        let unknown = Layovers.find([flight("a2", "BR49 - DFW > TPE", "2027-02-21", "23:05", nil, no: "BR49"), flight("b2", "BR184 - TPE > NRT", "2027-02-23", "07:55", "12:00", no: "BR184")]).first!
        XCTAssertEqual("Connection at TPE: arrival time missing", unknown.headText)
        XCTAssertTrue(unknown.noteText.hasPrefix("Add the arrival time for BR49"))
    }
}

/// Ports of TripItemTest, CategoriesTest and CheckoutBeforeFlightTest.
final class TripItemTests: XCTestCase {
    private func item(_ type: String = "Lodging", _ kind: ItemKind = .EVENT, flight: String = "", location: String = "", address: String = "") -> TripItem {
        TripItem(id: "x", kind: kind, type: type, title: "t", location: location, address: address, date: d(2027, 3, 1), start: nil, end: nil,
                 flight: flight, confirmation: "", phone: "", cost: nil, transport: "", notes: "")
    }
    func testDirectionsButtons() {
        let co = item("Lodging", .HOTEL_OUT, address: "1 Rizal Park Dr, Manila")
        XCTAssertFalse(co.needsTravel); XCTAssertTrue(co.wantsDirectionsButton)
        XCTAssertFalse(item("Lodging", .HOTEL_OUT).wantsDirectionsButton)
        let f = item("Lodging", .FLIGHT, address: "Terminal 3"); XCTAssertTrue(f.needsTravel); XCTAssertFalse(f.wantsDirectionsButton)
        let e = item("Lodging", .EVENT); XCTAssertFalse(e.needsTravel); XCTAssertFalse(e.wantsDirectionsButton)
    }
    func testTransportTypes() {
        XCTAssertTrue(Categories.isTransport(item("Flight", .FLIGHT, flight: "BR49")))
        for t in ["Transport", "Boat", "Ferry", "Train", "Bus", "Drive", "Taxi", "Rideshare", "Van transfer", "Car rental"] { XCTAssertTrue(Categories.isTransport(item(t)), t) }
        for t in ["Activity", "Meal", "Carnival"] { XCTAssertFalse(Categories.isTransport(item(t)), t) }
    }
    func testActivityTypes() {
        for t in ["Activity", "Meal", "Wedding", "Tour", "Meeting", "Event", ""] { XCTAssertTrue(Categories.isActivity(item(t)), t) }
        for t in ["Hotel", "Lodging", "Transport", "Flight"] { XCTAssertFalse(Categories.isActivity(item(t)), t) }
        XCTAssertFalse(Categories.isActivity(item("Lodging", .HOTEL_IN)))
        XCTAssertFalse(Categories.isActivity(item("Flight", .FLIGHT, flight: "BR49")))
        for t in ["Flight", "Activity", "Meal", "Transport", "Wedding", "Hotel", "Boat", ""] { XCTAssertFalse(Categories.isTransport(item(t)) && Categories.isActivity(item(t))) }
    }
    func testPlacePhotoAndNoun() {
        XCTAssertTrue(Categories.wantsPlacePhoto(item("Meal", location: "Nobu Malibu")))
        XCTAssertTrue(Categories.wantsPlacePhoto(item("Activity", address: "1 Main St")))
        XCTAssertFalse(Categories.wantsPlacePhoto(item("Meal")))
        XCTAssertFalse(Categories.wantsPlacePhoto(item("Transport", location: "Airport shuttle")))
        XCTAssertFalse(Categories.wantsPlacePhoto(item("Flight", .FLIGHT, flight: "BR49", location: "TPE")))
        XCTAssertFalse(Categories.wantsPlacePhoto(item("Lodging", .HOTEL_IN, location: "The Strings")))
        for t in ["Meal", "Food", "Restaurant", "Dinner", "Lunch", "Breakfast", "Brunch", "Cafe"] { XCTAssertEqual("restaurant", Categories.placeNoun(t)) }
        for t in ["Activity", "Wedding", "Tour", "Meeting", "Event", ""] { XCTAssertEqual("place", Categories.placeNoun(t)) }
    }

    private func fl(_ date: String, _ time: String, _ no: String = "PR431") -> EventEntity {
        EventEntity(id: "f\(date)\(time)", date: date, startTime: time, endTime: nil, type: "Flight", title: "PAL \(no) — NRT → MNL",
                    location: "Tokyo Narita (NRT)", address: "Narita International Airport, Japan", flight: no, confirmation: "C2PWL6", cost: nil, transport: "Flight", notes: "")
    }
    private func hotel(_ outDate: String, _ outTime: String?) -> HotelEntity {
        HotelEntity(id: "h1", name: "The Strings by InterContinental Tokyo", address: "2-16-1 Konan, Minato-ku, Tokyo", checkInDate: "2027-02-23",
                    checkInTime: "15:00", checkOutDate: outDate, checkOutTime: outTime, confirmation: "86582339", phone: "+81 3-5783-1111", cost: 981.38, notes: "Classic Room")
    }
    private func out(_ items: [TripItem]) -> TripItem { items.first { $0.kind == .HOTEL_OUT }! }

    func testLeaveTimeIsFlightMinusTwoHoursMinusTravelByTheChosenWay() {
        let items = TripBuilder.build([fl("2027-02-25", "09:20")], [hotel("2027-02-25", "12:00")], airportBufferMin: 120) { _, _ in TripBuilder.Travel(seconds: 75 * 60, mode: "Transit") }
        let day = items.filter { $0.date.description == "2027-02-25" }
        XCTAssertEqual([.HOTEL_OUT, .FLIGHT], day.map { $0.kind })
        let o = day.first!
        XCTAssertEqual(dt(2027, 2, 25, 6, 5), o.start)
        XCTAssertEqual("Check out & leave: The Strings by InterContinental Tokyo", o.title)
        XCTAssertTrue(o.notes.hasPrefix("Leave the hotel by 6:05 AM for your 9:20 AM flight PR431: 1 h 15 min by transit + 2 h at the airport. The hotel's check-out time is 12:00 PM."), o.notes)
        XCTAssertTrue(o.notes.hasSuffix("Classic Room"))
    }
    func testAtLeastTwoHoursAtTheAirportEvenIfTheSettingIsLower() {
        let drive50: (TripItem, TripItem) -> TripBuilder.Travel? = { _, _ in TripBuilder.Travel(seconds: 50 * 60, mode: "Drive") }
        XCTAssertEqual(dt(2027, 2, 25, 6, 30), out(TripBuilder.build([fl("2027-02-25", "09:20")], [hotel("2027-02-25", "12:00")], airportBufferMin: 60, travel: drive50)).start)
        XCTAssertEqual(dt(2027, 2, 25, 5, 30), out(TripBuilder.build([fl("2027-02-25", "09:20")], [hotel("2027-02-25", "12:00")], airportBufferMin: 180, travel: drive50)).start)
    }
    func testUnknownTravelTimeUsesAnHourAndSaysItIsAnEstimate() {
        let o = out(TripBuilder.build([fl("2027-02-25", "10:00")], [hotel("2027-02-25", nil)]))
        XCTAssertEqual(dt(2027, 2, 25, 7, 0), o.start); XCTAssertTrue(o.notes.contains("about 1 h to the airport (estimate)"))
    }
    func testGoesBeforeTheFirstMorningFlightAndNeverBeforeMidnight() {
        XCTAssertEqual(dt(2027, 2, 25, 3, 0), out(TripBuilder.build([fl("2027-02-25", "06:00", "A1"), fl("2027-02-25", "10:30", "A2")], [hotel("2027-02-25", "12:00")])).start)
        XCTAssertEqual(dt(2027, 2, 25, 0, 0), out(TripBuilder.build([fl("2027-02-25", "01:30")], [hotel("2027-02-25", "11:00")])).start)
    }
    func testLaterFlightsAndOtherDaysLeaveCheckOutAlone() {
        let later = out(TripBuilder.build([fl("2027-02-25", "15:00")], [hotel("2027-02-25", "12:00")]))
        XCTAssertEqual(dt(2027, 2, 25, 12, 0), later.start); XCTAssertEqual("Classic Room", later.notes); XCTAssertTrue(later.title.hasPrefix("Check out:"))
        XCTAssertEqual(dt(2027, 2, 25, 12, 0), out(TripBuilder.build([fl("2027-02-24", "09:20")], [hotel("2027-02-25", "12:00")])).start)
        let raw = TripBuilder.build([fl("2027-02-25", "09:20")], [hotel("2027-02-25", "12:00")], adjustCheckouts: false)
        XCTAssertEqual(dt(2027, 2, 25, 12, 0), out(raw).start); XCTAssertEqual(1, TripBuilder.checkoutFlightPairs(raw).count)
    }
    func testTheFlightStillStartsFromTheHotelAfterCheckOutMoves() {
        let items = TripBuilder.build([fl("2027-02-25", "09:20")], [hotel("2027-02-25", "12:00")])
        XCTAssertEqual(.address("2-16-1 Konan, Minato-ku, Tokyo"), OriginResolver.previousStop(items.first { $0.isFlight }!, items)?.place)
    }
    func testFinishedAndSkipped() {
        var i = item("Activity"); i.date = d(2026, 11, 26); i.start = dt(2026, 11, 26, 9, 30)
        XCTAssertEqual(dt(2026, 11, 26, 10, 30), i.endKey)
        i.end = dt(2026, 11, 26, 11, 0); XCTAssertEqual(dt(2026, 11, 26, 11, 0), i.endKey)
        i.end = dt(2026, 11, 26, 8, 0); XCTAssertEqual(dt(2026, 11, 26, 10, 30), i.endKey)
        i.start = nil; i.end = nil; XCTAssertEqual(dt(2026, 11, 26, 23, 59), i.endKey)
        i.status = "Skipped"; XCTAssertTrue(i.skipped)
    }
}
