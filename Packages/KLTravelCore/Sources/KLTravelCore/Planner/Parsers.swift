import Foundation

// Port of planner/core/Parsers.kt.

public enum PlannerAirlines {
    public static let NAMES: [(String, String)] = [
        ("WN", "Southwest"), ("AA", "American"), ("DL", "Delta"), ("UA", "United"), ("B6", "JetBlue"),
        ("AS", "Alaska"), ("NK", "Spirit"), ("F9", "Frontier"), ("G4", "Allegiant"), ("HA", "Hawaiian"),
        ("SY", "Sun Country"), ("AC", "Air Canada"), ("WS", "WestJet"), ("5J", "Cebu Pacific"),
        ("DG", "Cebgo"), ("PR", "Philippine Airlines"), ("BR", "EVA"), ("CI", "China Airlines"),
        ("JL", "Japan Airlines"), ("NH", "ANA"), ("KE", "Korean Air"), ("OZ", "Asiana"),
        ("SQ", "Singapore"), ("CX", "Cathay Pacific"), ("QF", "Qantas"), ("BA", "British Airways"),
        ("LH", "Lufthansa"), ("AF", "Air France"), ("KL", "KLM"), ("EK", "Emirates"), ("QR", "Qatar"),
        ("TK", "Turkish"), ("EY", "Etihad"), ("VS", "Virgin Atlantic"), ("IB", "Iberia"), ("LX", "Swiss"),
        ("AY", "Finnair"), ("FR", "Ryanair"), ("U2", "easyJet"), ("VY", "Vueling"), ("AM", "Aeromexico"),
    ]
    static let NAME_MAP: [String: String] = Dictionary(NAMES, uniquingKeysWith: { a, _ in a })
    public static let DOMAINS: [(String, String)] = [
        ("southwest.com", "WN"), ("aa.com", "AA"), ("delta.com", "DL"), ("united.com", "UA"),
        ("jetblue.com", "B6"), ("alaskaair.com", "AS"), ("spirit.com", "NK"), ("flyfrontier.com", "F9"),
        ("allegiantair.com", "G4"), ("hawaiianairlines.com", "HA"), ("aircanada.com", "AC"),
        ("westjet.com", "WS"), ("cebupacificair.com", "5J"), ("mycebupacific.com", "5J"),
        ("philippineairlines.com", "PR"), ("evaair.com", "BR"), ("singaporeair.com", "SQ"),
    ]
    public static func name(_ code: String) -> String { NAME_MAP[code.uppercased()] ?? code.uppercased() }
    public static func codeFromSender(_ from: String) -> String? {
        let f = from.lowercased()
        return DOMAINS.first { f.contains($0.0) }?.1
    }
}

private let CANCEL = Rx("cancel", ignoreCase: true)

/// IHG reservation confirmations.
public enum IhgParser {
    public static func parse(_ m: EmailMessage) -> ParseResult {
        guard let name = firstGroup(m.subject, Rx("(?i)reservation at (.+?) is confirmed")) else { return .skipped("IHG", "Not a booking confirmation") }
        let t = TextClean.clean(m.body)
        let conf = firstGroup(t, Rx("Confirmation\\s*#\\s*([A-Z0-9]+)")) ?? firstGroup(m.subject, Rx("#(\\d{6,})")) ?? ""
        var addr = ""
        if var a = firstGroup(t, Rx("Address:\\s*\\n(.+?)\\nFront Desk:", dotAll: true)) {
            a = a.replacingOccurrences(of: "\n", with: " ")
            a = Rx("\\b([A-Z]{2})(\\d{5})\\b").replace(a, "$1 $2")
            a = Rx("\\s+United States$").replace(a, "")
            a = Rx(",\\s*,").replace(a, ",")
            addr = Rx("\\s+").replace(a, " ").trimmed
        }
        let phone = firstGroup(t, Rx("Front Desk:\\s*\\ntel:(\\+?\\d+)")) ?? ""
        let dates = Rx("(\\d{1,2} [A-Z][a-z]{2} \\d{4})\\s*-\\s*(\\d{1,2} [A-Z][a-z]{2} \\d{4})").find(t)
        let times = Rx("(?i)Check in\\s+(\\d{1,2}:\\d{2}\\s*[ap]m)\\s*/\\s*Check out\\s+(\\d{1,2}:\\d{2}\\s*[ap]m)").find(t)
        let cost = firstGroup(t, Rx("Total charges\\s+([\\d,]+\\.\\d{2})"))
        let rate = firstGroup(t, Rx("\\nRate\\n(.+?)\\n"))
        let room = firstGroup(t, Rx("Room details\\n(.+?)\\n"))
        let rooms = firstGroup(t, Rx("Reservation\\s+(\\d+ Rooms?)"))
        let adults = firstGroup(t, Rx("(\\d+ Adults?)"))
        let primary = firstGroup(t, Rx("\\n(.+?), Primary"))
        let ra = [rooms, adults].compactMap { $0 }.joined(separator: ", ")
        let notes = [rate.map { "\($0) rate" }, room, ra.isEmpty ? nil : ra, primary.map { "\($0) primary" }].compactMap { $0 }.joined(separator: "; ")
        var warn: [String] = []
        if dates == nil { warn.append("Could not find stay dates") }
        let row = LodgingRow(name: name, address: addr, checkInDate: dates?.group(1) ?? "", checkInTime: times?.group(1) ?? "",
                             checkOutDate: dates?.group(2) ?? "", checkOutTime: times?.group(2) ?? "", confirmation: conf, phone: phone,
                             cost: cost ?? "", notes: notes).normalized(ref: m.date)
        return ParseResult([.lodging(row, emailId: m.id, source: "IHG confirmation", notes: warn)], "IHG")
    }
}

/// OpenTable reservation confirmations.
public enum OpenTableParser {
    public static func parse(_ m: EmailMessage) -> ParseResult {
        if CANCEL.containsMatch(in: m.subject) { return .skipped("OpenTable", "Cancellation email") }
        guard let name = firstGroup(m.subject, Rx("(?i)reservation confirmation for (.+)$")) else { return .skipped("OpenTable", "Not a booking confirmation") }
        let t = TextClean.clean(m.body)
        let table = Rx("Table for (\\d+) on ([A-Za-z]+, [A-Za-z]+ \\d{1,2}, \\d{4}) at (\\d{1,2}:\\d{2}\\s*[ap]m)", ignoreCase: true).find(t)
        let conf = firstGroup(t, Rx("Confirmation #:\\s*(\\w+)")) ?? ""
        let who = firstGroup(t, Rx("\\nName:\\s*(.+)"))
        let phone = firstGroup(t, Rx("\\nPhone:\\s*(.+)"))
        let addrRx = Rx("^\\d+ .+ [A-Z]{2} \\d{5}(-\\d{4})?$")
        let addr = t.components(separatedBy: "\n").first { addrRx.matches($0) } ?? ""
        var warn: [String] = []
        if table == nil { warn.append("Could not find the reservation date/time") }
        let time = Normalize.time(table?.group(3))
        let meal = mealFor(time)
        let party = table?.group(1)
        var title = "\(meal) — \(name)"
        if let p = party { title += " (Table for \(p))" }
        let notes = [who.map { "Name: \($0)" }, phone.map { "Phone \($0)" }].compactMap { $0 }.joined(separator: "; ")
        let row = EventRow(date: table?.group(2) ?? "", startTime: time ?? "", type: "Meal", title: title, location: name, address: addr,
                           confirmation: conf, notes: notes).normalized(ref: m.date)
        return ParseResult([.event(row, emailId: m.id, source: "OpenTable confirmation", notes: warn)], "OpenTable")
    }

    private static let HM = Rx("(\\d{1,2}):(\\d{2}) ([AP])M")
    public static func mealFor(_ time: String?) -> String {
        guard let time, let m = HM.find(time) else { return "Meal" }
        var h = Int(m.group(1))! % 12
        if m.group(3) == "P" { h += 12 }
        return h < 11 ? "Breakfast" : (h < 15 ? "Lunch" : "Dinner")
    }
}

/// Expedia itinerary emails. Only hotel stays are turned into rows.
public enum ExpediaParser {
    public static func parse(_ m: EmailMessage) -> ParseResult {
        if CANCEL.containsMatch(in: m.subject) { return .skipped("Expedia", "Cancellation email") }
        if !m.subject.startsWithIgnoreCase("Expedia travel confirmation") { return .skipped("Expedia", "Not a booking confirmation") }
        let t = TextClean.clean(m.body)
        let lines = t.components(separatedBy: "\n")
        if !t.containsIgnoreCase("hotel is confirmed") {
            return .skipped("Expedia", "Expedia flight/car/package confirmation: add it by hand or use the AI fallback")
        }
        let itineraryIdx = lines.firstIndex { $0.hasPrefix("Expedia itinerary:") } ?? -1
        let name = itineraryIdx > 0 ? lines[itineraryIdx - 1] : ""
        let conf = firstGroup(t, Rx("Expedia itinerary:\\s*(\\d+)")) ?? ""
        let travelerIdx = lines.firstIndex { $0.hasPrefix("Traveler Details") } ?? -1
        let checkInIdx = lines.firstIndex { $0.equalsIgnoreCase("Check-in") } ?? -1
        let paxRx = Rx("^(Adults?|Children|Child|Infants?),? ?\\d+$")
        let addr = (travelerIdx >= 0 && checkInIdx > travelerIdx)
            ? lines[(travelerIdx + 1)..<checkInIdx].filter { !paxRx.matches($0) }.joined(separator: ", ") : ""
        let dates = Rx("Check-in\\nCheck-out\\n([A-Za-z]{3}, [A-Za-z]{3} \\d{1,2})\\n([A-Za-z]{3}, [A-Za-z]{3} \\d{1,2})").find(t)
        let inTime = firstGroup(t, Rx("(?i)Check-in time starts at (\\d{1,2}:\\d{2}\\s*[ap]m)"))
        let outTime = firstGroup(t, Rx("(?i)Check-in time starts at .+\\n(\\d{1,2}:\\d{2}\\s*[ap]m)"))
        let cost = firstGroup(t, Rx("\\nTotal\\n\\$?([\\d,]+\\.\\d{2})"))
        let tel = firstGroup(t, Rx("Tel:\\s*(\\+?[\\d ()\\-]+)"))
        let adults = firstGroup(t, Rx("Adults?,\\s*(\\d+)"))
        let roomRx = Rx("^You booked \\d+ rooms?\\.$", ignoreCase: true)
        let roomIdx = lines.firstIndex { roomRx.matches($0) } ?? -1
        var roomLines: [String] = []
        if roomIdx >= 0 {
            for l in lines.dropFirst(roomIdx + 1) { if l.hasPrefix("Change or cancel") { break }; roomLines.append(l) }
            roomLines = Array(roomLines.prefix(3))
        }
        let rooms = firstGroup(t, Rx("You booked (\\d+ rooms?)\\.", ignoreCase: true))
        let cancel = firstGroup(t, Rx("(Free cancellation until .+?\\(property local time\\))"))
        let reservedFor = firstGroup(t, Rx("Reserved for (.+?)\\."))
        let ra = [rooms, adults.map { "\($0) adults" }].compactMap { $0 }.joined(separator: ", ")
        let notes = (roomLines + [ra.isEmpty ? nil : ra, cancel, reservedFor.map { "Reserved for \($0)" }].compactMap { $0 }).joined(separator: "; ")
        var warn: [String] = []
        if name.isBlank { warn.append("Could not find the hotel name") }
        if dates == nil { warn.append("Could not find stay dates") }
        let row = LodgingRow(name: name, address: addr, checkInDate: dates?.group(1) ?? "", checkInTime: inTime ?? "",
                             checkOutDate: dates?.group(2) ?? "", checkOutTime: outTime ?? "", confirmation: conf,
                             phone: tel.map { $0.hasPrefix("+") ? $0 : "+\($0)" } ?? "", cost: cost ?? "", notes: notes).normalized(ref: m.date)
        return ParseResult([.lodging(row, emailId: m.id, source: "Expedia confirmation", notes: warn)], "Expedia")
    }
}

/// Cebu Pacific / Cebgo itinerary receipts.
public enum CebuParser {
    private static let SEGMENT = Rx("(?m)^([A-Z]{3})-([A-Z]{3})\\n([A-Z0-9]{2}\\d{2,4})\\n(\\d{1,2} [A-Za-z]{3} \\d{4}) DEPARTURE\\n(\\d{1,2}:\\d{2}[ap]m) (.+)\\n(\\d{1,2} [A-Za-z]{3} \\d{4}) ARRIVAL\\n(\\d{1,2}:\\d{2}[ap]m) (.+)")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if !m.subject.containsIgnoreCase("Itinerary Receipt") && !m.subject.containsIgnoreCase("booking") { return .skipped("Cebu Pacific", "Not a booking confirmation") }
        let t = TextClean.clean(m.body)
        let segments = SEGMENT.findAll(t)
        if segments.isEmpty { return .unknown() }
        let conf = firstGroup(t, Rx("BOOKING REFERENCE NO\\.?\\n([A-Z0-9]{5,8})")) ?? ""
        let totalText = Rx("([A-Z]{3}) ([\\d,]+\\.\\d{2})").find(t.substringAfter("Payment Details", missing: "")).map { "\($0.group(1)) \($0.group(2))" }
        let guest = t.substringAfter("Guest Details", missing: "")
        let pax = Rx("(?m)^(MR|MS|MRS|MISS|MSTR|MX)\\s+(\\S+)\\s+(.+)$").findAll(guest)
        let seatRx = Rx("Seat\\s*(\\d{1,2}[A-K])")
        let seatsByPax: [(String, [String])] = pax.enumerated().map { (i, p) in
            let end = i + 1 < pax.count ? pax[i + 1].start : guest.utf16Length
            let chunk = guest.utf16Sub(p.start, end)
            return (p.group(2).capitalizedFirst, seatRx.findAll(chunk).map { $0.group(1) })
        }
        let operated = firstGroup(t, Rx("Flight operated by:\\s*(.+)"))
        let drafts: [Draft] = segments.enumerated().map { (i, s) in
            let from = s.group(1), to = s.group(2), flight = s.group(3)
            let seats = seatsByPax.compactMap { (n, list) in list.getOrNil(i).map { "\(n) \($0)" } }
            let airportName = s.group(6).substringAfterLast(" - ").trimmed
            let code = String(flight.prefix(2))
            let note = [(i == 0 && totalText != nil) ? "Total \(totalText!) for the whole booking" : nil, operated.map { "Operated by \($0)" }].compactMap { $0 }.joined(separator: "; ")
            let row = EventRow(date: s.group(4), startTime: s.group(5), endTime: s.group(8), type: "Flight",
                               title: "\(PlannerAirlines.name(code)) \(flight) - \(from) > \(to)", location: "\(airportName) (\(from))",
                               address: airportName, flightNo: flight, confirmation: conf,
                               cost: i == 0 ? (totalText?.substringAfter(" ").replacingOccurrences(of: ",", with: "") ?? "") : "",
                               notes: note, seat: seats.joined(separator: " / "), cabin: "Economy",
                               currency: i == 0 ? (totalText?.substringBefore(" ") ?? "") : "",
                               paid: (i == 0 && totalText != nil) ? m.date.description : "").normalized(ref: m.date)
            return .event(row, emailId: m.id, source: "Cebu Pacific itinerary", notes: [])
        }
        return ParseResult(drafts, "Cebu Pacific")
    }
}

/// Best-effort rules for everything else.
public enum GenericParser {
    private static let CODES = PlannerAirlines.NAMES.map { $0.0 }.joined(separator: "|")
    private static let FLIGHT_CODE = Rx("\\b(\(CODES))\\s?(\\d{2,4})\\b")
    private static let FLIGHT_WORD = Rx("(?i)\\bflight\\s*(?:number|no\\.?|#)?\\s*[:#]?\\s*(\\d{2,4})\\b")
    private static let CONF = Rx("(?i:confirmation|record locator|booking\\s+ref(?:erence)?|reservation|PNR)\\s*(?i:number|no\\.?|code|#)?\\s*[:#]?\\s*\\n?\\s*([A-Z0-9]{5,8})\\b")
    private static let NOT_CODES: Set<String> = ["NUMBER", "DETAILS", "CONFIRM", "CONFIRMED", "STATUS", "ACCOUNT"]
    static let TIME = Rx("(?i)\\b\\d{1,2}:\\d{2}\\s?[ap]\\.?m\\.?")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if CANCEL.containsMatch(in: m.subject) { return .skipped("Generic", "Cancellation email") }
        let t = TextClean.clean(m.body)
        let conf = CONF.findAll(t).map { $0.group(1) }.first { !NOT_CODES.contains($0) && ($0.contains(where: { $0.isNumber }) || $0.count == 6) } ?? ""
        let hasStay = Rx("(?i)check-?\\s?in").containsMatch(in: t) && Rx("(?i)check-?\\s?out").containsMatch(in: t)
        if hasStay, let stay = lodging(m, t, conf) { return ParseResult([stay], "Generic") }
        let flights = flights(m, t, conf)
        if !flights.isEmpty { return ParseResult(flights, "Generic") }
        return .unknown()
    }

    private static func lodging(_ m: EmailMessage, _ t: String, _ conf: String) -> Draft? {
        func windowAfter(_ label: Rx) -> String? { label.find(t).map { t.utf16Sub($0.end, $0.end + 80) } }
        guard let inW = windowAfter(Rx("(?i)check-?\\s?in(?:\\s*date)?\\s*[:\\-]?")),
              let outW = windowAfter(Rx("(?i)check-?\\s?out(?:\\s*date)?\\s*[:\\-]?")),
              let inDate = Normalize.findDate(inW, ref: m.date), let outDate = Normalize.findDate(outW, ref: m.date) else { return nil }
        let name = [
            Rx("(?i)(?:reservation|booking|stay)\\s+(?:is\\s+confirmed\\s+)?(?:at|for)\\s+(.+?)(?:\\s+is\\s+confirmed|\\.|\\s+-\\s+|\\s+\\(|$)"),
            Rx("(?i)confirmed:\\s*(.+?)(?:\\s+-\\s+|$)"),
            Rx("(?i)^(?:re:\\s*)?(?:your\\s+)?(.+?)\\s+(?:reservation|booking)\\s+confirm"),
        ].lazy.compactMap { firstGroup(m.subject, $0) }.first ?? m.subject.trimmed
        var typeGuess = ""
        if m.from.containsIgnoreCase("airbnb") { typeGuess = "Airbnb" }
        else if m.from.containsIgnoreCase("vrbo") || m.from.containsIgnoreCase("homeaway") { typeGuess = "Vrbo" }
        else if Rx("(?i)campground|camping|RV park|KOA").containsMatch(in: t) { typeGuess = "Campground" }
        else if Rx("(?i)hostel").containsMatch(in: t) { typeGuess = "Hostel" }
        let row = LodgingRow(name: name, checkInDate: inDate, checkInTime: TIME.find(inW)?.value ?? "", checkOutDate: outDate,
                             checkOutTime: TIME.find(outW)?.value ?? "", confirmation: conf, type: typeGuess.ifEmpty("Hotel")).normalized(ref: m.date)
        return .lodging(row, emailId: m.id, source: "Email (rule-based)", notes: ["Low confidence: check every field before saving"])
    }

    private static func flights(_ m: EmailMessage, _ t: String, _ conf: String) -> [Draft] {
        let senderCode = PlannerAirlines.codeFromSender(m.from) ?? PlannerAirlines.codeFromSender(t)
        var found: [(String, Int)] = []
        func put(_ k: String, _ p: Int) { if !found.contains(where: { $0.0 == k }) { found.append((k, p)) } }
        for mm in FLIGHT_CODE.findAll(t) { put(mm.group(1) + mm.group(2), mm.start) }
        if found.isEmpty, let sc = senderCode { for mm in FLIGHT_WORD.findAll(t) { put(sc + mm.group(1), mm.start) } }
        let apRx = Rx("\\(([A-Z]{3})\\)")
        return found.prefix(6).map { (no, pos) in
            let window = t.utf16Sub(max(0, pos - 250), min(t.utf16Length, pos + 450))
            var airports: [String] = []
            for a in apRx.findAll(window).map({ $0.group(1) }) where !airports.contains(a) { airports.append(a) }
            let times = TIME.findAll(window).map { $0.value }
            let date = Normalize.findDate(window, ref: m.date) ?? Normalize.findDate(t, ref: m.date) ?? ""
            let code = String(no.prefix(2))
            let route = airports.count >= 2 ? " - \(airports[0]) > \(airports[1])" : ""
            let row = EventRow(date: date, startTime: times.getOrNil(0) ?? "", endTime: times.getOrNil(1) ?? "", type: "Flight",
                               title: "\(PlannerAirlines.name(code)) \(no)\(route)", location: airports.first.map { "(\($0))" } ?? "",
                               flightNo: no, confirmation: conf).normalized(ref: m.date)
            return .event(row, emailId: m.id, source: "Email (rule-based)", notes: ["Low confidence: check date, times and airports"])
        }
    }
}

/// SevenRooms restaurant reservations (3.6.1).
public enum SevenRoomsParser {
    private static let SUBJECT = Rx("(?i)reservation (?:at|for) (.+?)\\s*\\|\\s*(.+?)\\s+on\\s+(\\d{1,2}/\\d{1,2}/\\d{2,4})")
    private static let TIME = Rx("(?i)\\b(\\d{1,2}:\\d{2}\\s*[ap]\\.?m\\.?)")
    private static let PARTY = Rx("(?i)(?:party of|table for|guests:)\\s*(\\d{1,2})|(\\d{1,2})\\s+(?:guests|people|persons|adults)")
    private static let CONF = Rx("(?i)(?:confirmation|reservation)\\s*(?:number|no\\.?|#|code)\\s*[:#]?\\s*([A-Z0-9-]{4,})")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if CANCEL.containsMatch(in: m.subject) { return .skipped("SevenRooms", "Cancellation email") }
        guard let s = SUBJECT.find(m.subject) else { return GenericParser.parse(m) }
        let venue = s.group(1).trimmed, who = s.group(2).trimmed
        let t = TextClean.clean(m.body)
        let time = Normalize.time(TIME.find(t)?.group(1))
        let party = PARTY.find(t).map { $0.group(1).ifEmpty($0.group(2)) }
        let conf = CONF.find(t).map { $0.group(1) }.flatMap { $0.contains(where: { $0.isNumber }) ? $0 : nil } ?? ""
        let lines = t.components(separatedBy: "\n")
        let streetRx = Rx("^\\d+ [A-Za-z].*"), guestRx = Rx("(?i)guests?|ticket")
        let street = lines.firstIndex { streetRx.matches($0) && !guestRx.containsMatch(in: $0) } ?? -1
        var address = ""
        if street >= 0 {
            var parts = [lines[street]]
            if let next = lines.getOrNil(street + 1) {
                let n = Rx("^\\(.*?\\)\\s*").replace(next, "")
                if Rx("[A-Z]{2} \\d{5}").containsMatch(in: n) { parts.append(n) }
            }
            address = parts.joined(separator: ", ")
        }
        let cost = Rx("(?m)^Total\\s*\\$([\\d,]+\\.\\d{2})").find(t)?.group(1).replacingOccurrences(of: ",", with: "") ?? ""
        let phone = Rx("\\(\\d{3}\\) \\d{3}-\\d{4}").find(t)?.value
        let meal = OpenTableParser.mealFor(time)
        let warn = time == nil ? ["Could not find the reservation time"] : []
        let row = EventRow(date: s.group(3), startTime: time ?? "", type: "Meal",
                           title: "\(meal) — \(venue)" + (party.map { " (Table for \($0))" } ?? ""), location: venue, address: address,
                           confirmation: conf, cost: cost, notes: ["Name: \(who)", phone.map { "Phone \($0)" }].compactMap { $0 }.joined(separator: "; ")).normalized(ref: m.date)
        return ParseResult([.event(row, emailId: m.id, source: "SevenRooms confirmation", notes: warn)], "SevenRooms")
    }
}

public enum EmailParsers {
    public static func parse(_ m: EmailMessage) -> ParseResult {
        let from = m.from.lowercased()
        var r: ParseResult
        if from.contains("ihg.com") { r = IhgParser.parse(m) }
        else if from.contains("opentable") { r = OpenTableParser.parse(m) }
        else if from.contains("sevenrooms") { r = SevenRoomsParser.parse(m) }
        else if from.contains("flyfrontier") { r = FrontierParser.parse(m) }
        else if from.contains("chasetravel") { r = ChaseTravelParser.parse(m) }
        else if from.contains("stubhub") { r = StubHubParser.parse(m) }
        else if from.contains("ticketmaster") { r = TicketmasterParser.parse(m) }
        else if from.contains("rover.com") { r = RoverParser.parse(m) }
        else if from.contains("parking") || Rx("(?i)parking").containsMatch(in: m.subject) { r = ParkingParser.parse(m) }
        else if from.contains("expedia") { r = ExpediaParser.parse(m) }
        else if from.contains("cebupacific") { r = CebuParser.parse(m) }
        else {
            r = GenericParser.parse(m)
            if r.unrecognized { let l = LabeledBookingParser.parse(m); if !l.unrecognized { r = l } }
        }
        r.drafts = CostFill.fill(r.drafts, m)
        return r
    }
}

/// 5.11.2: a booking that came in with no cost gets the email's total (and its currency), when there's a clear one.
public enum CostFill {
    public static func fill(_ drafts: [Draft], _ m: EmailMessage) -> [Draft] {
        guard drafts.count == 1 else { return drafts }
        let text = TextClean.clean(m.subject + "\n" + m.body)
        return drafts.map { d in
            switch d {
            case .event(var r, _, _, _):
                guard r.cost.isBlank, let (n, c) = Money.findTotal(text) else { return d }
                r.cost = n; r.currency = r.currency.ifBlank(c); return d.with(event: r)
            case .lodging(var r, _, _, _):
                guard r.cost.isBlank, let (n, c) = Money.findTotal(text) else { return d }
                r.cost = n; r.currency = r.currency.ifBlank(c); return d.with(lodging: r)
            }
        }
    }
}
