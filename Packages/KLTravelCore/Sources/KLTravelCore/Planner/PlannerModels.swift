import Foundation

// Port of planner/core/Models.kt, Schema.kt, EditMatch.kt, TextClean.kt, Links.kt, Hotels.kt, EmailExport.kt.

private let TIME_OK = Rx("^\\d{1,2}:\\d{2} [AP]M$")
private let DATE_OK = Rx("^\\d{4}-\\d{2}-\\d{2}$")
private let NUMBER_OK = Rx("^-?\\d+(\\.\\d+)?$")

/// One row of the Events tab, in template column order.
public struct EventRow: Hashable, Codable, Sendable {
    public var date = "", startTime = "", endTime = "", type = "Activity", title = "", location = "", address = ""
    public var flightNo = "", confirmation = "", cost = "", transport = "", notes = "", seat = "", aircraft = "", cabin = ""
    /// 5.11.0: the cost's currency ("JPY"); blank = your "Show costs in" currency.
    public var currency = ""
    /// 5.11.0: the day it was paid (yyyy-MM-dd); blank = not paid yet.
    public var paid = ""
    /// 5.12.0: "Skipped" when the group didn't do it.
    public var status = ""

    public init(date: String = "", startTime: String = "", endTime: String = "", type: String = "Activity", title: String = "",
                location: String = "", address: String = "", flightNo: String = "", confirmation: String = "", cost: String = "",
                transport: String = "", notes: String = "", seat: String = "", aircraft: String = "", cabin: String = "",
                currency: String = "", paid: String = "", status: String = "") {
        self.date = date; self.startTime = startTime; self.endTime = endTime; self.type = type; self.title = title
        self.location = location; self.address = address; self.flightNo = flightNo; self.confirmation = confirmation
        self.cost = cost; self.transport = transport; self.notes = notes; self.seat = seat; self.aircraft = aircraft
        self.cabin = cabin; self.currency = currency; self.paid = paid; self.status = status
    }

    public func toCells() -> [String] {
        [date, startTime, endTime, type, title, location, address, flightNo, confirmation, cost, transport, notes, seat, aircraft, cabin, currency, paid, status]
    }

    public func normalized(ref: LocalDate = LocalDate.now()) -> EventRow {
        let t = type.isBlank && flightNo.isNotBlank ? "Flight" : type
        var c = self
        c.date = Normalize.date(date, ref: ref) ?? date.trimmed
        c.startTime = Normalize.time(startTime) ?? startTime.trimmed
        c.endTime = Normalize.time(endTime) ?? endTime.trimmed
        c.type = Normalize.canonical(t, Schema.TYPES).ifEmpty("Other")
        c.title = title.trimmed; c.location = location.trimmed; c.address = address.trimmed
        c.flightNo = Normalize.flightNo(flightNo) ?? flightNo.trimmed.uppercased()
        c.confirmation = confirmation.trimmed
        c.cost = cost.isBlank ? "" : (Normalize.cost(cost) ?? cost.trimmed)
        c.transport = Normalize.canonical(transport, Schema.TRANSPORTS)
        c.notes = notes.trimmed
        c.seat = Normalize.seat(seat)
        c.aircraft = aircraft.trimmed
        c.cabin = Normalize.canonical(cabin, Schema.CABINS)
        c.currency = Money.code(currency)
        c.paid = paid.isBlank ? "" : (Normalize.date(paid, ref: ref) ?? paid.trimmed)
        return c
    }

    /// Problems that should block saving. Call on a normalized row.
    public func problems() -> [String] {
        var out: [String] = []
        if date.isBlank { out.append("Date is required") } else if !DATE_OK.matches(date) { out.append("Date not recognized: \"\(date)\"") }
        if title.isBlank { out.append("Title is required") }
        if startTime.isNotBlank && !TIME_OK.matches(startTime) { out.append("Start time not recognized: \"\(startTime)\"") }
        if endTime.isNotBlank && !TIME_OK.matches(endTime) { out.append("End time not recognized: \"\(endTime)\"") }
        if cost.isNotBlank && !NUMBER_OK.matches(cost) { out.append("Cost must be a number") }
        out += Money.problems(currency, paid)
        if flightNo.isNotBlank && Normalize.flightNo(flightNo) == nil { out.append("Flight # looks wrong (example: WN1934)") }
        return out
    }
}

/// One row of the Lodging tab, in template column order.
public struct LodgingRow: Hashable, Codable, Sendable {
    public var name = "", address = "", checkInDate = "", checkInTime = "", checkOutDate = "", checkOutTime = ""
    public var confirmation = "", phone = "", cost = "", notes = "", website = "", type = "Hotel", currency = "", paid = ""

    public init(name: String = "", address: String = "", checkInDate: String = "", checkInTime: String = "", checkOutDate: String = "",
                checkOutTime: String = "", confirmation: String = "", phone: String = "", cost: String = "", notes: String = "",
                website: String = "", type: String = "Hotel", currency: String = "", paid: String = "") {
        self.name = name; self.address = address; self.checkInDate = checkInDate; self.checkInTime = checkInTime
        self.checkOutDate = checkOutDate; self.checkOutTime = checkOutTime; self.confirmation = confirmation; self.phone = phone
        self.cost = cost; self.notes = notes; self.website = website; self.type = type; self.currency = currency; self.paid = paid
    }

    public func toCells() -> [String] {
        [name, address, checkInDate, checkInTime, checkOutDate, checkOutTime, confirmation, phone, cost, notes, website, type, currency, paid]
    }

    public func normalized(ref: LocalDate = LocalDate.now()) -> LodgingRow {
        var c = self
        c.name = name.trimmed; c.address = address.trimmed
        c.checkInDate = Normalize.date(checkInDate, ref: ref) ?? checkInDate.trimmed
        c.checkInTime = Normalize.time(checkInTime) ?? checkInTime.trimmed
        c.checkOutDate = Normalize.date(checkOutDate, ref: ref) ?? checkOutDate.trimmed
        c.checkOutTime = Normalize.time(checkOutTime) ?? checkOutTime.trimmed
        c.confirmation = confirmation.trimmed
        c.phone = Normalize.phone(phone)
        c.cost = cost.isBlank ? "" : (Normalize.cost(cost) ?? cost.trimmed)
        c.notes = notes.trimmed; c.website = website.trimmed
        c.type = Normalize.canonical(type, Schema.LODGING_TYPES).ifEmpty("Hotel")
        c.currency = Money.code(currency)
        c.paid = paid.isBlank ? "" : (Normalize.date(paid, ref: ref) ?? paid.trimmed)
        return c
    }

    public func problems() -> [String] {
        var out: [String] = []
        if name.isBlank { out.append("Lodging name is required") }
        if checkInDate.isBlank { out.append("Check-in date is required") } else if !DATE_OK.matches(checkInDate) { out.append("Check-in date not recognized: \"\(checkInDate)\"") }
        if checkOutDate.isBlank { out.append("Check-out date is required") } else if !DATE_OK.matches(checkOutDate) { out.append("Check-out date not recognized: \"\(checkOutDate)\"") }
        if DATE_OK.matches(checkInDate) && DATE_OK.matches(checkOutDate) && checkOutDate < checkInDate { out.append("Check-out is before check-in") }
        if checkInTime.isNotBlank && !TIME_OK.matches(checkInTime) { out.append("Check-in time not recognized: \"\(checkInTime)\"") }
        if checkOutTime.isNotBlank && !TIME_OK.matches(checkOutTime) { out.append("Check-out time not recognized: \"\(checkOutTime)\"") }
        out += Money.problems(currency, paid)
        if cost.isNotBlank && !NUMBER_OK.matches(cost) { out.append("Cost must be a number") }
        return out
    }
}

/// A row proposed from an email, waiting for the user's approval.
public enum Draft: Hashable, Sendable {
    case event(EventRow, emailId: String, source: String, notes: [String] = [])
    case lodging(LodgingRow, emailId: String, source: String, notes: [String] = [])

    public var emailId: String { switch self { case .event(_, let e, _, _), .lodging(_, let e, _, _): e } }
    public var source: String { switch self { case .event(_, _, let s, _), .lodging(_, _, let s, _): s } }
    public var notes: [String] { switch self { case .event(_, _, _, let n), .lodging(_, _, _, let n): n } }
    public var eventRow: EventRow? { if case .event(let r, _, _, _) = self { return r }; return nil }
    public var lodgingRow: LodgingRow? { if case .lodging(let r, _, _, _) = self { return r }; return nil }
    /// Stable key used to hide emails that were already imported.
    public func key() -> String {
        switch self {
        case .event(let r, _, _, _): "E|\(r.confirmation)|\(r.date)|\(r.flightNo)|\(r.title)".lowercased()
        case .lodging(let r, _, _, _): "L|\(r.confirmation)|\(r.checkInDate)|\(r.name)".lowercased()
        }
    }
    public func with(event r: EventRow) -> Draft { if case .event(_, let e, let s, let n) = self { return .event(r, emailId: e, source: s, notes: n) }; return self }
    public func with(lodging r: LodgingRow) -> Draft { if case .lodging(_, let e, let s, let n) = self { return .lodging(r, emailId: e, source: s, notes: n) }; return self }
}

public struct EmailMessage: Hashable, Sendable {
    public let id: String, from: String, subject: String, date: LocalDate, body: String
    public init(id: String, from: String, subject: String, date: LocalDate, body: String) {
        self.id = id; self.from = from; self.subject = subject; self.date = date
        // "\r\n" is one Character in Swift, so line splitting differs between Linux and iPhone unless it is normalized here.
        self.body = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }
}

public struct ParseResult: Hashable, Sendable {
    public var drafts: [Draft]
    public var parser: String
    /// Set when the email was recognized but intentionally produced nothing (cancellation, marketing...).
    public var skipReason: String? = nil
    /// True when no rule recognized the email at all.
    public var unrecognized: Bool = false
    public init(_ drafts: [Draft], _ parser: String, skipReason: String? = nil, unrecognized: Bool = false) {
        self.drafts = drafts; self.parser = parser; self.skipReason = skipReason; self.unrecognized = unrecognized
    }
    public static func skipped(_ parser: String, _ reason: String) -> ParseResult { ParseResult([], parser, skipReason: reason) }
    public static func unknown() -> ParseResult { ParseResult([], "none", unrecognized: true) }
}

/// Column layout of the "KL Travel - New Trip Template" sheet. Do not reorder.
public enum Schema {
    public static let TEMPLATE_ID = "1MJ4WKVJwA5wH8YEtU49SzjKEl8cdId8kQz94jEKgKLo"
    public static let TEMPLATE_VERSION = "3.0"
    public static let TAB_EVENTS = "Events"
    public static let TAB_LODGING = "Lodging"
    public static let EVENT_HEADERS = ["Date", "Start Time", "End Time", "Type", "Title", "Location", "Address", "Flight #",
                                       "Confirmation #", "Cost", "Transport", "Notes", "Seat", "Aircraft", "Cabin", "Currency", "Paid", "Status"]
    public static let LODGING_HEADERS = ["Lodging Name", "Address", "Check-In Date", "Check-In Time", "Check-Out Date",
                                         "Check-Out Time", "Confirmation #", "Phone", "Cost", "Notes", "Website", "Type", "Currency", "Paid"]
    public static let TYPES = ["Flight", "Transport", "Boat", "Ferry", "Train", "Bus", "Drive", "Lodging", "Meal", "Activity", "Tour", "Wedding", "Event", "Other"]
    public static let ACTIVITY_TYPES = ["Activity", "Tour", "Meal", "Wedding", "Event", "Other"]
    public static let TRAVEL_TYPES = ["Flight", "Transport", "Boat", "Ferry", "Train", "Bus", "Drive"]
    public static func isTravelType(_ type: String) -> Bool { TRAVEL_TYPES.contains { $0.equalsIgnoreCase(type) } }
    public static let LODGING_TYPES = ["Hotel", "Motel", "Resort", "Airbnb", "Vrbo", "Bed & Breakfast", "Hostel", "Campground",
                                       "RV Park", "Cabin", "Timeshare", "Friends/Family", "Other"]
    public static let CABINS = ["Economy", "Premium Economy", "Business", "First"]
    public static let TRANSPORTS = ["Drive", "Rideshare", "Transit", "Walk"]
}

/// Finds the sheet row an entry opened in KL Travel came from, so "Edit" can rewrite that exact row.
public enum EditMatch {
    public struct Key: Hashable, Sendable {
        public let tab: String, a: String, b: String, c: String
        public init(_ tab: String, _ a: String, _ b: String, _ c: String) { self.tab = tab; self.a = a; self.b = b; self.c = c }
    }
    private static let WS = Rx("\\s+")
    private static func cleanTitle(_ t: String) -> String { WS.replace(t.trimmed.lowercased(), " ") }

    public static func eventKey(_ date: String, _ startTime: String, _ title: String) -> Key {
        Key(Schema.TAB_EVENTS, Normalize.date(date) ?? date.trimmed, Normalize.time(startTime) ?? "", cleanTitle(title))
    }
    public static func lodgingKey(_ name: String, _ checkInDate: String) -> Key {
        Key(Schema.TAB_LODGING, name.trimmed.lowercased(), Normalize.date(checkInDate) ?? checkInDate.trimmed, "")
    }
    public static func keyOf(_ tab: String, _ row: [String]) -> Key {
        tab == Schema.TAB_EVENTS ? eventKey(row.getOrNil(0) ?? "", row.getOrNil(1) ?? "", row.getOrNil(4) ?? "")
            : lodgingKey(row.getOrNil(0) ?? "", row.getOrNil(2) ?? "")
    }
    /// 1-based sheet row of the first data row matching [key] ([rows] includes the header row), or nil.
    public static func find(_ rows: [[String]], _ key: Key) -> Int? {
        for (i, r) in rows.enumerated() where i > 0 && r.contains(where: { $0.isNotBlank }) && keyOf(key.tab, r) == key { return i + 1 }
        if key.tab == Schema.TAB_EVENTS {
            let same = rows.enumerated().filter { (i, r) in
                guard i > 0, r.contains(where: { $0.isNotBlank }) else { return false }
                let k = keyOf(key.tab, r); return k.a == key.a && k.c == key.c
            }
            if same.count == 1 { return same[0].offset + 1 }
        }
        return nil
    }
    private static func g(_ c: [String], _ i: Int) -> String { (c.getOrNil(i) ?? "").trimmed }
    public static func eventFromCells(_ c: [String]) -> EventRow {
        EventRow(date: g(c, 0), startTime: g(c, 1), endTime: g(c, 2), type: g(c, 3), title: g(c, 4), location: g(c, 5), address: g(c, 6),
                 flightNo: g(c, 7), confirmation: g(c, 8), cost: g(c, 9).replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: ""),
                 transport: g(c, 10), notes: g(c, 11), seat: g(c, 12), aircraft: g(c, 13), cabin: g(c, 14), currency: g(c, 15), paid: g(c, 16), status: g(c, 17))
    }
    public static func lodgingFromCells(_ c: [String]) -> LodgingRow {
        LodgingRow(name: g(c, 0), address: g(c, 1), checkInDate: g(c, 2), checkInTime: g(c, 3), checkOutDate: g(c, 4), checkOutTime: g(c, 5),
                   confirmation: g(c, 6), phone: g(c, 7), cost: g(c, 8).replacingOccurrences(of: "$", with: "").replacingOccurrences(of: ",", with: ""),
                   notes: g(c, 9), website: g(c, 10), type: g(c, 11).ifBlank("Hotel"), currency: g(c, 12), paid: g(c, 13))
    }
}

/// Makes email bodies readable for the regex parsers.
public enum TextClean {
    private static let ENTITIES: [(String, String)] = [
        ("&zwnj;", ""), ("&zwj;", ""), ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
        ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&rsquo;", "'"), ("&lsquo;", "'"),
        ("&ndash;", "-"), ("&mdash;", "—"), ("&hellip;", "…"), ("&bull;", "•"),
    ]
    private static let NUM_ENT = Rx("&#(\\d+);")
    private static let EMPTY_LINK = Rx("\\[\\]\\(\\s*https?://[^)\\s]*\\)?")
    private static let URL = Rx("https?://\\S+"), MAILTO = Rx("mailto:\\S+"), SPACES = Rx("[ \\t]+")

    public static func clean(_ raw: String) -> String {
        var s = raw
        for (k, v) in ENTITIES { s = s.replacingOccurrences(of: k, with: v) }
        s = NUM_ENT.replace(s) { m in
            guard let code = Int(m.group(1)), code != 8204, code != 8203, code != 8202, let u = UnicodeScalar(code) else { return "" }
            return String(Character(u))
        }
        s = s.replacingOccurrences(of: "\u{200C}", with: "").replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{00AD}", with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
        s = EMPTY_LINK.replace(s, " ")
        s = URL.replace(s, " ")
        s = MAILTO.replace(s, " ")
        s = s.replacingOccurrences(of: "|", with: "\n")
        return s.components(separatedBy: "\n").map { SPACES.replace($0.replacingOccurrences(of: "\r", with: ""), " ").trimmed }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static let BLOCKS = Rx("<(script|style|head)[^>]*>.*?</\\1>", ignoreCase: true, dotAll: true)
    private static let BREAKS = Rx("<br\\s*/?>|</p>|</div>|</tr>|</li>|</h\\d>|</td>|</th>", ignoreCase: true)
    private static let TAGS = Rx("<[^>]+>", dotAll: true)
    /// Very small HTML-to-text for messages that only have an HTML part.
    public static func htmlToText(_ html: String) -> String {
        TAGS.replace(BREAKS.replace(BLOCKS.replace(html, " "), "\n"), " ")
    }
}

/// Deep links into Google Flights / Hotels; manage-booking pages.
public enum Links {
    static func enc(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-_.*")
        return (s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s).replacingOccurrences(of: "%20", with: "+")
    }
    private static let ROUTE = Rx("\\b([A-Z]{3}) ?(?:>|to|-) ?([A-Z]{3})\\b")
    public static func flightsSearch(_ title: String, _ date: String, location: String = "") -> String {
        var q = ""
        if let r = ROUTE.find(title) { q = "Flights from \(r.group(1)) to \(r.group(2))" } else { q = "Flights" }
        if date.isNotBlank { q += " on \(date)" }
        return "https://www.google.com/travel/flights?q=\(enc(q))"
    }
    public static func hotelsSearch(_ kind: String, _ place: String, _ checkIn: String, _ checkOut: String) -> String {
        let label: String
        if kind.isBlank || kind.equalsIgnoreCase("Hotel") { label = "Hotels" }
        else if kind.equalsIgnoreCase("Friends/Family") { label = "places to stay" }
        else if kind.lowercased().hasSuffix("s") { label = kind }
        else { label = "\(kind)s" }
        var q = label
        if place.isNotBlank { q += " in \(place)" }
        if checkIn.isNotBlank { q += " \(checkIn)" }
        if checkOut.isNotBlank { q += " to \(checkOut)" }
        return "https://www.google.com/travel/search?q=\(enc(q))"
    }
    public static func manageBookingUrl(_ name: String, _ website: String) -> String {
        if website.isNotBlank { return withScheme(website) }
        return HotelChains.manageBookingUrl(name) ?? hotelWebsiteSearch(name)
    }
    static func withScheme(_ url: String) -> String {
        let t = url.trimmed
        return t.lowercased().hasPrefix("http://") || t.lowercased().hasPrefix("https://") ? t : "https://\(t)"
    }
    public static func hotelWebsiteSearch(_ name: String) -> String { "https://www.google.com/search?q=\(enc("\(name) official website"))" }
    private static let SHEET = Rx("/spreadsheets/d/([a-zA-Z0-9_-]{20,})"), BARE = Rx("^[a-zA-Z0-9_-]{25,}$")
    public static func sheetId(_ input: String) -> String? {
        let s = input.trimmed
        if let m = SHEET.find(s) { return m.group(1) }
        return BARE.matches(s) ? s : nil
    }
    public static func sheetUrl(_ id: String) -> String { "https://docs.google.com/spreadsheets/d/\(id)/edit" }
}

/// Known hotel-chain "manage booking" pages (planner/core/Hotels.kt).
public enum HotelChains {
    static let CHAINS: [([String], String)] = [
        (["marriott", "ritz-carlton", "st. regis", "w hotel", "westin", "sheraton", "renaissance", "le méridien", "le meridien", "delta hotels",
          "gaylord", "autograph collection", "tribute portfolio", "edition hotel", "luxury collection", "courtyard by marriott", "residence inn",
          "springhill", "fairfield inn", "towneplace", "ac hotel", "moxy", "element by westin", "four points", "protea hotel", "city express",
          "design hotels"], "https://www.marriott.com/reservation/lookupReservation.mi"),
        (["hilton", "waldorf astoria", "conrad hotel", "canopy by hilton", "signia", "curio collection", "doubletree", "tapestry collection",
          "embassy suites", "hilton garden inn", "hampton inn", "tru by hilton", "homewood suites", "home2 suites", "motto by hilton"],
         "https://www.hilton.com/en/book/reservation/find/"),
        (["hyatt", "andaz", "thompson hotels", "alila", "miraval", "unbound collection"], "https://www.hyatt.com/res/en-US/find"),
        (["intercontinental", "kimpton", "hotel indigo", "regent hotel", "six senses", "crowne plaza", "voco", "holiday inn", "staybridge suites",
          "candlewood suites", "vignette collection", "even hotel"], "https://www.ihg.com/hotels/us/en/stay-mgmt/ManageYourStay"),
        (["raffles", "fairmont", "sofitel", "mondrian hotel", "mövenpick", "movenpick", "pullman hotel", "swissôtel", "swissotel", "novotel",
          "mercure hotel", "ibis", "orient express", "25hours", "mama shelter", "the hoxton", "rixos"], "https://all.accor.com/cancellation/searchForm.action"),
        (["shangri-la", "kerry hotel", "hotel jen"], "https://www.shangri-la.com/corporate/golden-circle/online-services/reservations-query/"),
        (["the peninsula", "peninsula manila", "peninsula hong kong", "peninsula tokyo", "peninsula shanghai", "peninsula beijing", "peninsula paris",
          "peninsula london", "peninsula chicago", "peninsula beverly hills", "peninsula bangkok", "peninsula istanbul"], "https://www.peninsula.com/en/default"),
        (["mandarin oriental"], "https://www.mandarinoriental.com/en/fans-of-mo/login"),
        (["four seasons"], "https://www.fourseasons.com/content/fourseasons/en/booking/find_reservations/"),
        (["dusit thani", "dusitd2", "dusit princess", "dusit devarana", "asai hotel"], "https://www.dusit.com/my-account/"),
        (["rosewood hotel", "rosewood manor", "new world hotel", "carlyle & co"], "https://www.rosewoodhotels.com/en/myaccount"),
        (["banyan tree", "angsana", "cassia hotel", "dhawa", "garrya"], "https://www.banyantree.com/booking"),
        (["radisson", "park inn", "park plaza", "country inn & suites"], "https://www.radissonhotels.com/en-us/reservation/search"),
        (["wyndham", "ramada", "days inn", "super 8", "howard johnson", "la quinta", "microtel", "baymont", "wingate by wyndham", "hawthorn suites",
          "tryp by wyndham", "dolce hotel", "dazzler", "travelodge", "americinn"], "https://www.wyndhamhotels.com/find-reservation"),
        (["comfort inn", "quality inn", "clarion hotel", "sleep inn", "econo lodge", "rodeway inn", "cambria hotel", "woodspring suites",
          "suburban studios", "mainstay suites", "ascend hotel collection", "everhome suites"], "https://www.choicehotels.com/reservations"),
        (["best western"], "https://www.bestwestern.com/en-us/trips/find-reservation"),
        (["gran meliá", "gran melia", "meliá", "melia", "me by meliá", "me by melia", "innside", "sol house", "paradisus", "falcon's resort"],
         "https://www.melia.com/en/manage-reservation"),
        (["nh hotel", "nh collection", "nhow"], "https://www.nh-hotels.com/mynh"),
        (["jumeirah"], "https://www.jumeirah.com/en/stay"),
        (["taj hotel", "taj mahal palace", "vivanta", "seleqtions", "ginger hotel"], "https://www.tajhotels.com/en-in/my-account"),
        (["centara"], "https://www.centarahotelsresorts.com/centarareserve/user/login"),
        (["red roof"], "https://www.redroof.com/"),
    ]
    public static func manageBookingUrl(_ name: String) -> String? {
        let n = name.lowercased()
        return CHAINS.first { $0.0.contains { n.contains($0) } }?.1
    }
}

public enum EmailExport {
    public static func text(_ read: [(EmailMessage, String)], appVersion: String) -> String {
        var s = "KL Travel \(appVersion) -- \(read.count) email(s) from Email import\n"
        s += "Each email shows what the app made of it (\"Read as\"), then its text as the app sees it.\n\n"
        for (i, (m, outcome)) in read.enumerated() {
            s += "===== EMAIL \(i + 1) of \(read.count) =====\nFrom: \(m.from)\nSubject: \(m.subject)\nDate: \(m.date)\nRead as: \(outcome)\n-----\n"
            s += m.body.trimmed + "\n\n"
        }
        return s
    }
}
