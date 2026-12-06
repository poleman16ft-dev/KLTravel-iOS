import XCTest
@testable import KLTravelCore

/// Ports of planner/ParsersTest, VegasEmailsTest, LabeledBookingTest, CostFromEmailTest (parsing parts).
final class ParsersTests: XCTestCase {
    private func lodging(_ name: String) -> LodgingRow {
        let r = EmailParsers.parse(Fixtures.load(name)); XCTAssertEqual(1, r.drafts.count); return r.drafts[0].lodgingRow!
    }
    private func events(_ name: String) -> [EventRow] { EmailParsers.parse(Fixtures.load(name)).drafts.map { $0.eventRow! } }

    func testIhgHotelIndigo() {
        let row = lodging("ihg_hotel_indigo.txt")
        XCTAssertEqual(["Hotel Indigo Dallas Downtown", "1933 Main Street, Dallas, TX 75201", "2026-09-25", "3:00 PM", "2026-09-26", "12:00 PM", "61770838", "+1 214-741-7700", "0", "Hotel"],
                       [row.name, row.address, row.checkInDate, row.checkInTime, row.checkOutDate, row.checkOutTime, row.confirmation, row.phone, row.cost, row.type])
        XCTAssertEqual("Anniversary Free Night Flex rate; 1 King Bed Standard; 1 Room, 2 Adults; Luis Oliver primary", row.notes)
        XCTAssertTrue(row.problems().isEmpty)
    }
    func testIhgMarketingIsSkipped() {
        let r = EmailParsers.parse(Fixtures.load("ihg_marketing.txt"))
        XCTAssertTrue(r.drafts.isEmpty); XCTAssertNotNil(r.skipReason); XCTAssertFalse(r.unrecognized)
    }
    func testOpenTable() {
        let r = EmailParsers.parse(Fixtures.load("opentable_copper_creek.txt"))
        XCTAssertEqual(1, r.drafts.count)
        let row = r.drafts[0].eventRow!
        XCTAssertEqual(["2026-08-28", "7:30 PM", "Meal", "Dinner — Copper Creek Fine Texas Dining (Table for 4)", "Copper Creek Fine Texas Dining", "4401 Loop 322 Abilene, TX 79602", "246983", "Name: luis oliver; Phone (325) 692-4424"],
                       [row.date, row.startTime, row.type, row.title, row.location, row.address, row.confirmation, row.notes])
        XCTAssertTrue(row.problems().isEmpty)
        XCTAssertEqual("Cancellation email", EmailParsers.parse(Fixtures.load("opentable_cancellation.txt")).skipReason)
    }
    func testMealNamesFollowTheTime() {
        XCTAssertEqual("Breakfast", OpenTableParser.mealFor("8:00 AM")); XCTAssertEqual("Lunch", OpenTableParser.mealFor("12:30 PM"))
        XCTAssertEqual("Lunch", OpenTableParser.mealFor("2:59 PM")); XCTAssertEqual("Dinner", OpenTableParser.mealFor("3:00 PM"))
        XCTAssertEqual("Dinner", OpenTableParser.mealFor("7:30 PM")); XCTAssertEqual("Meal", OpenTableParser.mealFor(nil))
    }
    func testExpediaHotel() {
        let row = lodging("expedia_sweet_home.txt")
        XCTAssertEqual(["Sweet Home Boutique Hotel", "Corner J. Borja & Remolador Street, Tagbilaran, Bohol, 6300 Philippines", "2027-03-09", "2:00 PM", "2027-03-12", "12:00 PM", "73546751899457", "227.28", "+63 (8) 5017363", "Hotel"],
                       [row.name, row.address, row.checkInDate, row.checkInTime, row.checkOutDate, row.checkOutTime, row.confirmation, row.cost, row.phone, row.type])
        for s in ["Business Suite", "Free Breakfast", "1 room, 2 adults", "Reserved for luis oliver"] { XCTAssertTrue(row.notes.contains(s), s) }
        XCTAssertTrue(row.problems().isEmpty)
        let r = EmailParsers.parse(Fixtures.load("expedia_flight_other.txt")); XCTAssertTrue(r.drafts.isEmpty); XCTAssertNotNil(r.skipReason)
    }
    func testCebuFlightWithTwoTravellers() {
        let r = EmailParsers.parse(Fixtures.load("cebu_ojhwvm.txt"))
        XCTAssertEqual(1, r.drafts.count)
        let row = r.drafts[0].eventRow!
        XCTAssertEqual(["2027-03-09", "1:35 PM", "3:20 PM", "Flight", "Cebgo DG6887 - ENI > TAG", "El Nido Airport (ENI)", "DG6887", "OJHWVM", "Luis 2A / Sabrina 2B", "Economy", "19430.64", "PHP"],
                       [row.date, row.startTime, row.endTime, row.type, row.title, row.location, row.flightNo, row.confirmation, row.seat, row.cabin, row.cost, row.currency])
        XCTAssertTrue(row.paid.isNotBlank); XCTAssertTrue(row.notes.contains("PHP 19,430.64")); XCTAssertFalse(row.notes.contains(row.confirmation))
        XCTAssertTrue(row.problems().isEmpty)
    }
    func testCebuConnectingFlights() {
        let r = EmailParsers.parse(Fixtures.load("cebu_two_segments.txt"))
        XCTAssertEqual(2, r.drafts.count)
        let a = r.drafts[0].eventRow!, b = r.drafts[1].eventRow!
        XCTAssertEqual(["5J561", "Sam 12C", "DG6811", "Sam 3D", "Cebu Pacific 5J561 - MNL > CEB", "2026-11-01"], [a.flightNo, a.seat, b.flightNo, b.seat, a.title, b.date])
        XCTAssertNotEqual(r.drafts[0].key(), r.drafts[1].key())
        XCTAssertEqual(r.drafts[0].key(), EmailParsers.parse(Fixtures.load("cebu_two_segments.txt")).drafts[0].key())
    }
    func testGenericFlightAndHotel() {
        let r = EmailParsers.parse(Fixtures.load("generic_southwest.txt"))
        XCTAssertEqual(1, r.drafts.count)
        let d = r.drafts[0]; let e = d.eventRow!
        XCTAssertEqual(["WN1934", "X7K2QP", "2026-09-25", "4:25 PM", "5:50 PM"], [e.flightNo, e.confirmation, e.date, e.startTime, e.endTime])
        XCTAssertTrue(e.title.contains("CMH > DAL")); XCTAssertFalse(d.notes.isEmpty)
        let h = EmailParsers.parse(Fixtures.load("generic_marriott.txt")).drafts[0].lodgingRow!
        XCTAssertEqual(["Courtyard Dallas Downtown", "2026-09-25", "4:00 PM", "2026-09-26", "11:00 AM", "88812345", "Hotel"],
                       [h.name, h.checkInDate, h.checkInTime, h.checkOutDate, h.checkOutTime, h.confirmation, h.type])
        let a = lodging("generic_airbnb.txt"); XCTAssertEqual(["Casa del Sol", "HMXQ7RST", "Airbnb"], [a.name, a.confirmation, a.type])
        let c = lodging("generic_campground.txt"); XCTAssertEqual(["Pinewood Campground", "Campground"], [c.name, c.type])
        let u = EmailParsers.parse(Fixtures.load("generic_unknown.txt")); XCTAssertTrue(u.drafts.isEmpty); XCTAssertTrue(u.unrecognized); XCTAssertNil(u.skipReason)
    }

    // VegasEmailsTest
    func testFrontier() {
        let r = EmailParsers.parse(Fixtures.load("frontier_yfdh9p.txt"))
        XCTAssertEqual("Frontier", r.parser); XCTAssertEqual(2, r.drafts.count)
        let out = r.drafts[0].eventRow!, back = r.drafts[1].eventRow!
        XCTAssertEqual(["2026-11-26", "12:00 PM", "1:12 PM", "F91051", "Frontier F91051 - DFW > LAS", "Dallas/Ft. Worth (DFW)", "YFDH9P", "1089.92"],
                       [out.date, out.startTime, out.endTime, out.flightNo, out.title, out.location, out.confirmation, out.cost])
        XCTAssertEqual(["2026-11-28", "2:50 PM", "7:49 PM", "F93978", "Frontier F93978 - LAS > DFW", "Las Vegas (LAS)", "YFDH9P", ""],
                       [back.date, back.startTime, back.endTime, back.flightNo, back.title, back.location, back.confirmation, back.cost])
        XCTAssertTrue(back.notes.contains("Return flight") && back.notes.contains("Passengers: Luis Oliver, Sabrina Bajnauth"), back.notes)
        let b2 = events("frontier_wcrjky.txt")[1]
        XCTAssertEqual(["2026-11-28", "12:55 AM", "5:35 AM", "F91650", "WCRJKY"], [b2.date, b2.startTime, b2.endTime, b2.flightNo, b2.confirmation])
    }
    func testChaseTravelHotel() {
        let r = EmailParsers.parse(Fixtures.load("chase_mgm.txt"))
        XCTAssertEqual("Chase Travel", r.parser)
        let h = r.drafts.first!.lodgingRow!
        XCTAssertEqual(["MGM Grand Hotel & Casino", "3799 Las Vegas Blvd S Las Vegas NV 89109", "2026-11-26", "3:00 PM", "2026-11-28", "11:00 AM", "8NJM4HMP3B", "429.48", "Hotel"],
                       [h.name, h.address, h.checkInDate, h.checkInTime, h.checkOutDate, h.checkOutTime, h.confirmation, h.cost, h.type])
        XCTAssertEqual("Studio King, 1 King bed; 2 nights, 2 guests; Chase Travel trip ID 1031279189", h.notes)
    }
    func testSevenRooms() {
        let ws = events("sevenrooms_wicked_spoon.txt")[0]
        XCTAssertEqual(["2026-11-27", "12:00 PM", "Lunch — Wicked Spoon (Table for 2)", "3708 Las Vegas Boulevard South, Las Vegas, NV 89109", "166.9", "Name: Luis Oliver; Phone (702) 698-7870"],
                       [ws.date, ws.startTime, ws.title, ws.address, ws.cost, ws.notes])
        let lu = events("sevenrooms_luchini.txt")[0]
        XCTAssertEqual(["2026-11-26", "7:00 PM", "Dinner — Luchini (Table for 2)", "3799 South Las Vegas Boulevard, Las Vegas, NV 89109", ""],
                       [lu.date, lu.startTime, lu.title, lu.address, lu.cost])
    }
    func testTheConcertFromEveryEmailBecomesOneShow() {
        let ready = events("stubhub_ready_order.txt")[0]
        XCTAssertEqual(["2026-11-27", "7:00 PM", "Event", "Criss Angel (2 tickets)", "Criss Angel Theater at Planet Hollywood Resort & Casino", "658045017", "341.62", "Section 202 Row A"],
                       [ready.date, ready.startTime, ready.type, ready.title, ready.location, ready.confirmation, ready.cost, ready.seat])
        let thanks = events("stubhub_thanks.txt")[0]
        XCTAssertEqual(["2026-11-27", "7:00 PM", "Criss Angel (2 tickets)", "Section 202 Row A"], [thanks.date, thanks.startTime, thanks.title, thanks.seat])
        let here = events("stubhub_here.txt")[0]
        XCTAssertEqual(["2026-11-27", "7:00 PM", "Criss Angel"], [here.date, here.startTime, here.title])
        let tm = events("ticketmaster_transfer.txt")[0]
        XCTAssertEqual(["2026-11-27", "7:00 PM", "Alice Cooper & Criss Angel: WELCOME TO OUR NIGHTMARE", "Criss Angel Theater at Planet Hollywood, Las Vegas, NV", "Section 202 Row A Seats 4-5"],
                       [tm.date, tm.startTime, tm.title, tm.location, tm.seat])
        XCTAssertEqual("Account email, not tickets", EmailParsers.parse(Fixtures.load("ticketmaster_password.txt")).skipReason)
        let all = ["stubhub_ready_order.txt", "stubhub_thanks.txt", "stubhub_here.txt", "ticketmaster_transfer.txt"].flatMap { EmailParsers.parse(Fixtures.load($0)).drafts }
        let merged = SameShow.merge(all); XCTAssertEqual(1, merged.count)
        let show = merged[0].eventRow!
        XCTAssertEqual(["Alice Cooper & Criss Angel: WELCOME TO OUR NIGHTMARE", "658045017", "341.62", "Section 202 Row A Seats 4-5", "Criss Angel Theater at Planet Hollywood Resort & Casino"],
                       [show.title, show.confirmation, show.cost, show.seat, show.location])
        let two = (events("stubhub_here.txt") + events("sevenrooms_luchini.txt")).map { Draft.event($0, emailId: "x", source: "s") }
        XCTAssertEqual(2, SameShow.merge(two).count)
    }
    func testAirportParkingDropOffAndPickUp() {
        let ev = events("parking_ausby.txt"); let drop = ev[0], pick = ev[1]
        XCTAssertEqual(["2026-11-26", "9:30 AM", "Transport", "Park car — DFW Airport Parking North - Irving", "8605 N Freeport Pkwy, Irving, TX 75063", "AUS2026102423586788", "20.07", "Parking"],
                       [drop.date, drop.startTime, drop.type, drop.title, drop.address, drop.confirmation, drop.cost, drop.transport])
        XCTAssertTrue(drop.notes.hasPrefix("Parked until 2026-11-28 7:00 PM; Lot phone +1 214-494-1744; On-Demand Shuttle (10am - 9:30pm)"), drop.notes)
        XCTAssertEqual(["2026-11-28", "7:00 PM", "Pick up car — DFW Airport Parking North - Irving", ""], [pick.date, pick.startTime, pick.title, pick.cost])
        let receipt = EmailParsers.parse(Fixtures.load("parking_stripe_receipt.txt"))
        XCTAssertEqual("Parking", receipt.parser)
        let rd = receipt.drafts[0].eventRow!, rp = receipt.drafts[1].eventRow!
        XCTAssertEqual(["2026-11-26", "9:30 AM", "Park car — DFW Airport Parking North - Irving", "20.07"], [rd.date, rd.startTime, rd.title, rd.cost])
        XCTAssertEqual(["2026-11-28", "7:00 PM"], [rp.date, rp.startTime])
        let merged = SameShow.merge(EmailParsers.parse(Fixtures.load("parking_ausby.txt")).drafts + receipt.drafts).map { $0.eventRow! }
        XCTAssertEqual(2, merged.count); XCTAssertEqual("AUS2026102423586788", merged[0].confirmation); XCTAssertEqual("8605 N Freeport Pkwy, Irving, TX 75063", merged[0].address)
    }
    func testRover() {
        let r = EmailParsers.parse(Fixtures.load("rover_booked.txt"))
        XCTAssertEqual("Rover", r.parser)
        let e = r.drafts[0].eventRow!
        XCTAssertEqual(["2026-11-26", "Other", "Pet sitting — Bella and Rocky with Juliana", "196.47", "Until 2026-11-28; Rover booking (sitter: Juliana)"], [e.date, e.type, e.title, e.cost, e.notes])
        XCTAssertEqual("Rover message or request, not a confirmed booking", EmailParsers.parse(Fixtures.load("rover_request.txt")).skipReason)
    }
    func testUnknownEmailBecomesARowToCheck() {
        let m = EmailMessage(id: "x", from: "host@example.com", subject: "Fwd: Pool cabana for Friday", date: d(2026, 10, 25), body: "Hi Luis, your cabana is set for Friday, Nov 27, 2026 at 11 AM.")
        let dr = Fallback.draft(m); let e = dr.eventRow!
        XCTAssertEqual(["2026-11-27", "Other", "Pool cabana for Friday", "From host@example.com"], [e.date, e.type, e.title, e.notes])
        XCTAssertTrue(dr.notes[0].contains("check"))
    }

    // LabeledBookingTest
    private let asakusa = """
Dear Luis Oliver

<Reservation information>
Reservation ID：5939341
Name：Luis Oliver
Phone number：(+1) 5550100000
Email address：traveler@example.com
Date：February 24, 2027
Reservation courses：[60 minutes] Enjoy the history and culture of Asakusa! Very popular downtown tour plan!
Start time：09:00
Total：2
Total amount：20,000 JPY
Detail of fee：
1 car (2 passengers)：20,000 JPY × 1
Payment：Pay on-site
Address：12345 100 Example Ln
Note：

<Notice>
Cancellation Policy
According to the following cancellation policy, charges may apply for last-minute cancellations.
"""
    private func lp(_ body: String, _ subject: String = "Your reservation has been confirmed (Reservation ID: 5939341)", _ from: String = "info@urkt.in") -> ParseResult {
        EmailParsers.parse(EmailMessage(id: "u1", from: from, subject: subject, date: d(2026, 11, 19), body: body))
    }
    func testAsakusaTourIsReadFromItsLabelledLines() {
        let r = lp(asakusa)
        XCTAssertFalse(r.unrecognized); XCTAssertEqual("Labelled", r.parser)
        let e = r.drafts[0].eventRow!
        XCTAssertEqual(["2027-02-24", "9:00 AM", "10:00 AM", "Tour", "Enjoy the history and culture of Asakusa! Very popular downtown tour plan!", "5939341", "20000", "JPY", "", ""],
                       [e.date, e.startTime, e.endTime, e.type, e.title, e.confirmation, e.cost, e.currency, e.paid, e.location])
        XCTAssertTrue(e.notes.contains("2 people")); XCTAssertTrue(e.notes.contains("Payment: Pay on-site")); XCTAssertTrue(e.notes.contains("From info@urkt.in"))
    }
    func testPlainColonsAndAMeetingPointWork() {
        let body = "Booking number: AB12345\nTour date: March 3, 2027\nTour: Intramuros walking tour (2 hours)\nMeeting time: 2:30 PM\nMeeting point: Fort Santiago gate\nNumber of guests: 2\nTotal price: PHP 3,400"
        let e = lp(body, "Booking confirmed", "bookings@smalltours.ph").drafts[0].eventRow!
        XCTAssertEqual(["2027-03-03", "2:30 PM", "4:30 PM", "Intramuros walking tour (2 hours)", "Fort Santiago gate", "AB12345", "3400", "PHP"],
                       [e.date, e.startTime, e.endTime, e.title, e.location, e.confirmation, e.cost, e.currency])
        XCTAssertTrue(e.notes.contains("2 people"))
    }
    func testOrdinaryEmailsAndCancellationsAreLeftAlone() {
        XCTAssertTrue(lp("Name: Luis\nDate: February 24, 2027\nThanks for signing up!", "Welcome").unrecognized)
        XCTAssertTrue(lp("Reservation ID: 5939341\nHello there", "Hi").unrecognized)
        let c = lp(asakusa, "Your reservation has been cancelled (Reservation ID: 5939341)")
        XCTAssertEqual("Cancellation email", c.skipReason); XCTAssertTrue(c.drafts.isEmpty)
        XCTAssertNotEqual("Labelled", lp("Reservation ID: 12345678\nDate: March 5, 2027", "Your reservation", "member_services@opentable.com").parser)
    }

    // CostFromEmailTest
    func testFindsTheTotal() {
        func ft(_ s: String) -> [String]? { Money.findTotal(s).map { [$0.0, $0.1] } }
        XCTAssertEqual(["32560", "JPY"], ft("A5 Kuroge Wagyu Sirloin course ¥16,280/pp (¥32,560 total) + ¥300 seating charge"))
        XCTAssertEqual(["32560", "JPY"], ft("Course: ¥16,280 x 2\n合計：¥32,560"))
        XCTAssertEqual(["20000", "JPY"], ft("Total amount: 20,000 JPY"))
        XCTAssertEqual(["218", "USD"], ft("Order total: $218.00"))
        XCTAssertEqual(["3400", "PHP"], ft("Grand total PHP 3,400.00"))
        XCTAssertEqual(["45.50", "EUR"], ft("Your ticket costs €45.50."))
        XCTAssertNil(ft("Adults ¥2,000, children ¥1,000"))
        XCTAssertNil(ft("Table for 2 at 8:00 PM"))
        XCTAssertEqual("\"¥\"#,##0", Money.sheetPattern("JPY")); XCTAssertEqual("\"₱\"#,##0.00", Money.sheetPattern("PHP"))
    }
    func testCostFill() {
        let body = "Ginza Steak Shibuya\nFeb 23, 2027 20:00\n2 guests\nA5 Kuroge Wagyu course ¥16,280 x 2\nTotal: ¥32,560"
        let m = EmailMessage(id: "r1", from: "no-reply@res-reserve.com", subject: "【ResReserve】ご予約確定のお知らせ / Reservation confirmed", date: d(2026, 11, 11), body: body)
        let row = CostFill.fill([Fallback.draft(m)], m)[0].eventRow!
        XCTAssertEqual("32560", row.cost); XCTAssertEqual("JPY", row.currency)
        let e = Draft.event(EventRow(date: "2027-02-24", title: "Tour", cost: "25000", currency: "JPY"), emailId: "x", source: "Email")
        let m2 = EmailMessage(id: "r1", from: "a@b.c", subject: "s", date: d(2026, 11, 11), body: "Total: ¥99,999")
        XCTAssertEqual("25000", CostFill.fill([e], m2)[0].eventRow!.cost)
        let r = EmailParsers.parse(EmailMessage(id: "u1", from: "info@urkt.in", subject: "Your reservation has been confirmed (Reservation ID: 5939341)", date: d(2026, 11, 19),
                                                body: "Reservation ID：5939341\nDate：February 24, 2027\nStart time：09:00\nTotal amount：20,000 JPY\nPayment：Pay on-site"))
        XCTAssertEqual("20000", r.drafts[0].eventRow!.cost); XCTAssertEqual("JPY", r.drafts[0].eventRow!.currency)
    }
}
