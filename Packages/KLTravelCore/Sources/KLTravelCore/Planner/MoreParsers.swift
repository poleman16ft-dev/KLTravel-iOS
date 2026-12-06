import Foundation

// Port of planner/core/MoreParsers.kt (Frontier, Chase Travel, StubHub, Ticketmaster, SameShow, Parking, Rover,
// Fallback, LabeledBooking).

private func grab(_ s: String, _ re: Rx, _ group: Int = 1) -> String? {
    guard let m = re.find(s) else { return nil }
    let v = m.group(group).trimmed
    return v.isEmpty ? nil : v
}
private func money(_ s: String?) -> String { (s ?? "").replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "").trimmed }
private let CANCEL_RX = Rx("cancel", ignoreCase: true)

public enum FrontierParser {
    private static let SECTION = Rx("(?i)(Outbound|Return)\\s+Trip:\\s*(\\d{1,2}/\\d{1,2}/\\d{2,4})")
    private static let FLIGHT = Rx("(?is)Flight\\s*#\\s*(\\d{1,4})\\s+Departs\\s+([A-Z]{3})\\s+(\\d{1,2}(?::\\d{2})?\\s*[AP]M)\\s+(.+?)\\s+Arrives\\s+([A-Z]{3})\\s+(\\d{1,2}(?::\\d{2})?\\s*[AP]M)\\s+([^\\n]+)")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if CANCEL_RX.containsMatch(in: m.subject) { return .skipped("Frontier", "Cancellation email") }
        let t = TextClean.clean(m.body)
        let sections = SECTION.findAll(t)
        if sections.isEmpty { return GenericParser.parse(m) }
        let conf = grab(t, Rx("(?i)Confirmation\\s+Code\\s*:?\\s*([A-Z0-9]{6})")) ?? grab(m.subject, Rx("\\b([A-Z0-9]{6})\\b")) ?? ""
        let passengers = (grab(t, Rx("(?is)Passenger Details\\s+(.+?)\\s+Total Cost")) ?? "").components(separatedBy: "\n").map { $0.trimmed }.filter { !$0.isEmpty }
        let total = money(grab(t, Rx("(?i)\\nTotal\\s*\\$?([\\d,]+\\.\\d{2})")))
        var drafts: [Draft] = []
        for (i, sec) in sections.enumerated() {
            let end = sections.getOrNil(i + 1)?.start ?? t.utf16Length
            let block = t.utf16Sub(sec.end, end)
            for f in FLIGHT.findAll(block) {
                let no = f.group(1), from = f.group(2), dep = f.group(3), fromCity = f.group(4), to = f.group(5), arr = f.group(6)
                let first = drafts.isEmpty
                let notes = ["\(sec.group(1).capitalizedFirst) flight",
                             passengers.isEmpty ? nil : "Passengers: \(passengers.joined(separator: ", "))",
                             (first && !total.isEmpty) ? "Cost is the booking total (all flights and passengers)" : nil].compactMap { $0 }.joined(separator: "; ")
                let row = EventRow(date: sec.group(2), startTime: dep, endTime: arr, type: "Flight", title: "Frontier F9\(no) - \(from) > \(to)",
                                   location: "\(fromCity.trimmed) (\(from))", flightNo: "F9\(no)", confirmation: conf, cost: first ? total : "", notes: notes).normalized(ref: m.date)
                if !drafts.contains(where: { $0.eventRow?.flightNo == row.flightNo && $0.eventRow?.date == row.date }) {
                    drafts.append(.event(row, emailId: m.id, source: "Frontier confirmation", notes: []))
                }
            }
        }
        return drafts.isEmpty ? GenericParser.parse(m) : ParseResult(drafts, "Frontier")
    }
}

public enum ChaseTravelParser {
    private static let CHECK = Rx("(?is)Check-(in|out):\\s*(?:[A-Za-z]{3},\\s*)?([A-Za-z]{3,9}\\s+\\d{1,2},\\s*\\d{4})(?:,\\s*(\\d{1,2}:\\d{2}\\s*[ap]m))?")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if CANCEL_RX.containsMatch(in: m.subject) { return .skipped("Chase Travel", "Cancellation email") }
        let t = TextClean.clean(m.body)
        guard let confMatch = Rx("(?i)Stay confirmation:\\s*([A-Z0-9][A-Z0-9-]*)").find(t) else { return GenericParser.parse(m) }
        var conf = confMatch.group(1); while conf.hasSuffix("-") { conf.removeLast() }
        let lines = t.utf16Sub(confMatch.end).components(separatedBy: "\n").map { $0.trimmed }.filter { !$0.isEmpty }
        guard let name = lines.first else { return GenericParser.parse(m) }
        let room = lines.getOrNil(1).flatMap { $0.startsWithIgnoreCase("Check") ? nil : $0 }
        var checks: [String: (String, String)] = [:]
        for c in CHECK.findAll(t) { checks[c.group(1).lowercased()] = (c.group(2), c.group(3)) }
        guard let inn = checks["in"], let out = checks["out"] else { return GenericParser.parse(m) }
        let addrRx = Rx("^\\d+ .+ [A-Z]{2} \\d{5}(-\\d{4})?( US| USA)?$")
        let address = t.components(separatedBy: "\n").first { addrRx.matches($0.trimmed) }?.trimmed.removingSuffix(" USA").removingSuffix(" US") ?? ""
        let cost = money(grab(t, Rx("(?is)\\nStay\\s+\\$([\\d,]+\\.\\d{2})")))
        let guests = grab(t, Rx("(?i)(\\d+\\s+nights?,\\s*\\d+\\s+guests?)"))
        let tripId = grab(t, Rx("(?i)Trip ID:?\\s*#?\\s*(\\d+)"))
        let notes = [room, guests, tripId.map { "Chase Travel trip ID \($0)" }].compactMap { $0 }.joined(separator: "; ")
        let row = LodgingRow(name: name, address: address, checkInDate: inn.0, checkInTime: inn.1, checkOutDate: out.0, checkOutTime: out.1,
                             confirmation: conf, cost: cost, notes: notes, type: "Hotel").normalized(ref: m.date)
        return ParseResult([.lodging(row, emailId: m.id, source: "Chase Travel itinerary", notes: [])], "Chase Travel")
    }
}

public enum StubHubParser {
    private static let WHEN = Rx("(?im)^([A-Za-z]+day,\\s+[A-Za-z]+\\s+\\d{1,2},\\s+\\d{4})\\s*(?:-\\s*(\\d{1,2}:\\d{2}\\s*[AP]M))?$")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if Rx("(?i)cancel|refund|listing|sold|payout").containsMatch(in: m.subject) { return .skipped("StubHub", "Not a ticket purchase") }
        let t = TextClean.clean(m.body)
        guard let order = grab(t, Rx("(?i)Order\\s*#\\s*(\\d{5,})")) else { return .skipped("StubHub", "No order number") }
        let lines = t.components(separatedBy: "\n")
        guard let w = WHEN.find(t) else { return .skipped("StubHub", "No event date") }
        let idx = lines.firstIndex { $0.trimmed == w.value.trimmed } ?? -1
        let time = Normalize.time(w.group(2).ifEmpty(lines.getOrNil(idx + 1).flatMap { grab($0, Rx("^(\\d{1,2}:\\d{2}(?:\\s*[AP]M)?)", ignoreCase: true)) } ?? ""))
        let clockRx = Rx("^\\d{1,2}:\\d{2}")
        let afterDate = lines.dropFirst(idx + 1).filter { !clockRx.containsMatch(in: $0) }
        let beforeDate = lines.getOrNil(idx - 1) ?? ""
        let name = (beforeDate.isNotBlank && !Rx("(?i)order|confirmed|ready|tickets").containsMatch(in: beforeDate)) ? beforeDate : (afterDate.first ?? "")
        let venue = afterDate.first { $0 != name } ?? ""
        let qty = grab(t, Rx("(?i)(?:Qty\\s+(\\d+)|(\\d+)\\s+Ticket\\(s\\))")) ?? grab(t, Rx("(?i)(\\d+)\\s+Ticket\\(s\\)"))
        let section = grab(t, Rx("(?i:Section):?\\s+([A-Z0-9]{1,4})\\b"))
        let rowNo = grab(t, Rx("\\b(?i:Row):?\\s+([A-Z0-9]{1,3})\\b"))
        let cost = money(grab(t, Rx("(?i)Ticket\\(s\\)\\s*\\$([\\d,]+\\.\\d{2})")))
        let seat = [section.map { "Section \($0)" }, rowNo.map { "Row \($0)" }].compactMap { $0 }.joined(separator: " ")
        let row = EventRow(date: w.group(1), startTime: time ?? "", type: "Event", title: name.ifBlank("Event") + (qty.map { " (\($0) tickets)" } ?? ""),
                           location: venue.substringBefore(" - Complex").trimmed, confirmation: order, cost: cost,
                           notes: "StubHub order \(order); tickets are accepted in Ticketmaster", seat: seat).normalized(ref: m.date)
        return ParseResult([.event(row, emailId: m.id, source: "StubHub order", notes: time == nil ? ["Could not find the event time"] : [])], "StubHub")
    }
}

public enum TicketmasterParser {
    private static let WHEN = Rx("(?im)^(?:[A-Za-z]{3},\\s*)?([A-Za-z]{3,9}\\s+\\d{1,2}(?:,\\s*\\d{4})?)\\s*@\\s*(\\d{1,2}:\\d{2}\\s*[AP]M)$")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if Rx("(?i)password|sign.?in|account|verify|cancel").containsMatch(in: m.subject) { return .skipped("Ticketmaster", "Account email, not tickets") }
        let t = TextClean.clean(m.body)
        guard let w = WHEN.find(t) else { return GenericParser.parse(m) }
        let lines = t.components(separatedBy: "\n")
        let idx = lines.firstIndex { $0.trimmed == w.value.trimmed } ?? -1
        let name = lines.getOrNil(idx - 1) ?? ""
        let v = lines.getOrNil(idx + 1) ?? ""
        let venue = v.startsWithIgnoreCase("Section") ? "" : v
        let seats = lines.dropFirst(idx + 1).filter { $0.startsWithIgnoreCase("Section") }
        var seat = ""
        if !seats.isEmpty {
            let first = Rx("(?i)Section\\s+(\\S+),\\s*Row\\s+(\\S+),\\s*Seat\\s+(\\S+)")
            let parsed = seats.compactMap { first.find($0).map { ($0.group(1), $0.group(2), $0.group(3)) } }
            if !parsed.isEmpty && parsed.allSatisfy({ $0.0 == parsed[0].0 && $0.1 == parsed[0].1 }) {
                let nums = parsed.map { $0.2 }.stableSorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
                let ints = nums.compactMap { Int($0) }
                let list = (ints.count == nums.count && ints.count > 1 && ints.last! - ints.first! == ints.count - 1) ? "\(ints.first!)-\(ints.last!)" : nums.joined(separator: " ")
                seat = "Section \(parsed[0].0) Row \(parsed[0].1) Seat\(nums.count > 1 ? "s" : "") \(list)"
            } else { seat = seats.joined(separator: " / ") }
        }
        let transfer = Rx("(?i)transfer").containsMatch(in: m.subject + "\n" + t.take(400))
        let row = EventRow(date: w.group(1), startTime: w.group(2), type: "Event", title: name.ifBlank(m.subject), location: venue,
                           notes: transfer ? "Ticket transfer: accept it in the Ticketmaster app" : "Ticketmaster", seat: seat).normalized(ref: m.date)
        return ParseResult([.event(row, emailId: m.id, source: "Ticketmaster", notes: [])], "Ticketmaster")
    }
}

/// Several emails about one show become one row.
public enum SameShow {
    private static let PARKING_TITLE = Rx("^(Park car|Pick up car) — ")
    public static func merge(_ drafts: [Draft]) -> [Draft] {
        var out: [Draft] = []
        var byKey: [String: Int] = [:]
        for d in drafts {
            guard let e = d.eventRow else { out.append(d); continue }
            let show = e.type.equalsIgnoreCase("Event")
            let parking = e.type.equalsIgnoreCase("Transport") && PARKING_TITLE.containsMatch(in: e.title)
            if !(show || parking) || e.date.isBlank || e.startTime.isBlank { out.append(d); continue }
            let key = show ? "\(e.date)|\(e.startTime)" : "\(e.date)|\(e.startTime)|\(e.title.lowercased())"
            guard let at = byKey[key] else { byKey[key] = out.count; out.append(d); continue }
            let prev = out[at]
            var a = prev.eventRow!
            func pick(_ x: String, _ y: String) -> String { x.ifBlank(y) }
            if e.title.count > a.title.count { a.title = e.title }
            if e.location.count > a.location.count { a.location = e.location }
            a.address = pick(a.address, e.address); a.confirmation = pick(a.confirmation, e.confirmation); a.cost = pick(a.cost, e.cost)
            if e.seat.count > a.seat.count { a.seat = e.seat }
            var ns: [String] = []
            for n in [a.notes, e.notes] where n.isNotBlank && !ns.contains(n) { ns.append(n) }
            a.notes = ns.joined(separator: "; ")
            var dn: [String] = []
            for n in prev.notes + d.notes where !dn.contains(n) { dn.append(n) }
            out[at] = .event(a, emailId: prev.emailId, source: prev.source, notes: dn)
        }
        return out
    }
}

public enum ParkingParser {
    private static let DATES = Rx("(?i)Dates?:\\s*(\\S+)\\s+(?:to|-)\\s+(\\S+)")
    private static let TIMES = Rx("(?i)Times?:\\s*(\\d{1,2}:\\d{2}(?::\\d{2})?(?:\\s*[AP]M)?)\\s*(?:to|-)\\s*(\\d{1,2}:\\d{2}(?::\\d{2})?(?:\\s*[AP]M)?)")
    private static let SPAN = Rx("(?i)(\\d{1,2}/\\d{1,2}/\\d{2,4})\\s+(\\d{1,2}:\\d{2}\\s*[AP]M)\\s+to\\s+(\\d{1,2}/\\d{1,2}/\\d{2,4})\\s+(\\d{1,2}:\\d{2}\\s*[AP]M)")

    public static func parse(_ m: EmailMessage) -> ParseResult {
        if Rx("(?i)cancel|refund").containsMatch(in: m.subject) { return .skipped("Parking", "Cancellation email") }
        let t = TextClean.clean(m.body)
        let lines = t.components(separatedBy: "\n")
        let inDate: String, inTime: String, outDate: String, outTime: String
        if let dates = DATES.find(t), let times = TIMES.find(t) {
            inDate = dates.group(1); outDate = dates.group(2); inTime = times.group(1); outTime = times.group(2)
        } else if let span = SPAN.find(t) {
            inDate = span.group(1); inTime = span.group(2); outDate = span.group(3); outTime = span.group(4)
        } else { return GenericParser.parse(m) }
        let locIdx = lines.firstIndex { $0.equalsIgnoreCase("Parking Location") }
        let lot = (locIdx.flatMap { lines.getOrNil($0 + 1) }) ?? grab(t, Rx("(?i)Parking\\s*\\(([^)]+)\\)"))
            ?? grab(m.subject, Rx("(?i)(?:from|at)\\s+(.+?)(?:\\s+receipt|\\s*\\[|$)")) ?? "Parking"
        let streetRx = Rx("^\\d+ [A-Za-z].*"), hoursRx = Rx("(?i)hours?|minutes?")
        let streetIdx = lines.firstIndex { streetRx.matches($0) && !hoursRx.containsMatch(in: $0) } ?? -1
        var address = ""
        if streetIdx >= 0 {
            var p = [lines[streetIdx]]
            if let n = lines.getOrNil(streetIdx + 1), Rx("[A-Z]{2} \\d{5}").containsMatch(in: n) { p.append(n) }
            address = p.joined(separator: ", ")
        }
        let conf = grab(t, Rx("(?i)Confirmation\\s*(?:Number|No\\.?|#|Code)?\\s*[:#]\\s*([A-Z0-9-]{5,})")) ?? ""
        let cost = money(grab(t, Rx("(?i)(?:Total|Amount paid)\\s*:?\\s*\\$([\\d,]+\\.\\d{2})")))
        let phone = Rx("\\(?\\d{3}\\)?[ -]\\d{3}-\\d{4}").find(t).map { Normalize.phone($0.value) }
        let shuttle = lines.first { Rx("(?i)^•?\\s*On-Demand Shuttle").containsMatch(in: $0) }
        let inN = Normalize.date(inDate, ref: m.date) ?? "", outN = Normalize.date(outDate, ref: m.date) ?? ""
        let inT = Normalize.time(inTime) ?? "", outT = Normalize.time(outTime) ?? ""
        let common = [phone.map { "Lot phone \($0)" }, shuttle.map { $0.removingPrefix("•").trimmed }].compactMap { $0 }
        let until = [outN, outT].filter { $0.isNotBlank }.joined(separator: " ")
        let drop = EventRow(date: inN, startTime: inT, type: "Transport", title: "Park car — \(lot)", location: lot, address: address,
                            confirmation: conf, cost: cost, transport: "Parking", notes: (["Parked until \(until)"] + common).joined(separator: "; ")).normalized(ref: m.date)
        let pick = EventRow(date: outN, startTime: outT, type: "Transport", title: "Pick up car — \(lot)", location: lot, address: address,
                            confirmation: conf, transport: "Parking", notes: common.joined(separator: "; ")).normalized(ref: m.date)
        return ParseResult([.event(drop, emailId: m.id, source: "Parking reservation", notes: []), .event(pick, emailId: m.id, source: "Parking reservation", notes: [])], "Parking")
    }
}

public enum RoverParser {
    public static func parse(_ m: EmailMessage) -> ParseResult {
        let t = TextClean.clean(m.body)
        if CANCEL_RX.containsMatch(in: m.subject) { return .skipped("Rover", "Cancellation email") }
        guard let confirmed = Rx("(?i)(.+?)'s booking with (.+?) has been confirmed").find(t) else { return .skipped("Rover", "Rover message or request, not a confirmed booking") }
        guard let dates = Rx("(?i)Date\\(?s?\\)?:\\s*([A-Za-z]{3,9}\\s+\\d{1,2},\\s*\\d{4})(?:\\s*-\\s*([A-Za-z]{3,9}\\s+\\d{1,2},\\s*\\d{4}))?").find(t) else { return .skipped("Rover", "No booking dates") }
        let pets = confirmed.group(1).trimmed, sitter = confirmed.group(2).trimmed
        let service = grab(t, Rx("(?i)Service:\\s*(.+)")) ?? "Pet sitting"
        let paid = money(grab(t, Rx("(?i)You paid:\\s*\\$([\\d,]+\\.\\d{2})")))
        let end = dates.group(2).isBlank ? nil : Normalize.date(dates.group(2), ref: m.date)
        let row = EventRow(date: dates.group(1), type: "Other", title: "\(service) — \(pets) with \(sitter)", cost: paid,
                           notes: [end.map { "Until \($0)" }, "Rover booking (sitter: \(sitter))"].compactMap { $0 }.joined(separator: "; ")).normalized(ref: m.date)
        return ParseResult([.event(row, emailId: m.id, source: "Rover booking", notes: [])], "Rover")
    }
}

public enum Fallback {
    static let FWD = Rx("(?i)^\\s*((fwd?|fw|re)\\s*:\\s*)+")
    public static func draft(_ m: EmailMessage) -> Draft {
        let title = FWD.replace(m.subject, "").trimmed.ifBlank("Email from \(m.from)")
        let t = TextClean.clean(m.body)
        let date = Normalize.findDate(t, ref: m.date) ?? m.date.description
        let row = EventRow(date: date, type: "Other", title: title, notes: "From \(m.from)").normalized(ref: m.date)
        return .event(row, emailId: m.id, source: "Email (not read automatically)", notes: ["The app couldn't read this email: check the date and details, or untick it"])
    }
}

/// 5.10.0: "Label: value" booking emails from any sender.
public enum LabeledBookingParser {
    private static let LINE = Rx("^([A-Za-z][A-Za-z0-9 /&'.-]{1,40}?)\\s*[:：]\\s*(.*)$")
    private static let WS = Rx("\\s+")

    /// label (lowercase, single spaces) -> value, in order of first appearance.
    public static func fields(_ text: String) -> [(String, String)] {
        let lines = text.components(separatedBy: "\n").map { $0.trimmed }
        var out: [(String, String)] = []
        for (i, l) in lines.enumerated() {
            guard let m = LINE.find(l) else { continue }
            let key = WS.replace(m.group(1).lowercased(), " ").trimmed
            var v = m.group(2).trimmed
            if v.isEmpty { v = lines.getOrNil(i + 1).flatMap { LINE.containsMatch(in: $0) ? nil : $0 } ?? "" }
            if !out.contains(where: { $0.0 == key }) && !v.isEmpty { out.append((key, v)) }
        }
        return out
    }
    private static func first(_ f: [String: String], _ keys: [String]) -> String? { keys.lazy.compactMap { f[$0].flatMap { $0.isNotBlank ? $0 : nil } }.first }

    private static let ID_KEYS = ["reservation id", "reservation number", "reservation no", "reservation no.", "reservation code",
        "booking id", "booking number", "booking no", "booking no.", "booking reference", "booking code", "confirmation number",
        "confirmation no", "confirmation no.", "confirmation code", "confirmation", "order number", "order id", "reference number", "voucher number"]
    private static let DATE_KEYS = ["date", "tour date", "activity date", "reservation date", "visit date", "date of visit", "date of use",
        "service date", "usage date", "experience date", "event date", "pickup date", "pick-up date"]
    private static let TIME_KEYS = ["start time", "time", "starting time", "meeting time", "pickup time", "pick-up time", "departure time", "check-in time"]
    private static let END_KEYS = ["end time", "finish time", "ending time"]
    private static let TITLE_KEYS = ["reservation courses", "reservation course", "course", "courses", "plan", "tour", "tour name", "activity",
        "product", "product name", "experience", "package", "service", "menu", "item", "event", "class"]
    private static let COST_KEYS = ["total amount", "total price", "grand total", "amount", "price", "total", "fee", "total fee", "payment amount"]
    private static let PEOPLE_KEYS = ["number of people", "number of guests", "guests", "participants", "people", "pax", "party size", "total", "persons"]
    private static let PLACE_KEYS = ["meeting point", "meeting place", "meeting location", "pickup location", "pick-up location", "venue", "location", "place"]

    public static func paidDay(_ text: String, _ emailDay: LocalDate) -> String {
        if Rx("(?i)pay(?:ment)?\\s*(?:on[- ]?site|at the (?:venue|door|counter|hotel|property)|on arrival|later|in cash on)|pay on the day|unpaid|not (?:yet )?paid").containsMatch(in: text) { return "" }
        if Rx("(?i)\\b(paid|charged|payment (?:received|completed|successful|confirmed)|amount paid|total paid)\\b").containsMatch(in: text) { return emailDay.description }
        return ""
    }

    public static func parse(_ m: EmailMessage) -> ParseResult {
        let t = TextClean.clean(m.body)
        let fl = fields(t)
        var f: [String: String] = [:]; for (k, v) in fl { f[k] = v }
        let id = first(f, ID_KEYS).flatMap { Rx("[A-Za-z0-9-]{4,}").find($0)?.value }
        let date = first(f, DATE_KEYS).flatMap { Normalize.findDate($0, ref: m.date) ?? Normalize.date($0, ref: m.date) }
        guard let id, let date else { return .unknown() }
        let start = first(f, TIME_KEYS).flatMap { Normalize.time($0) } ?? ""
        let rawTitle = first(f, TITLE_KEYS)
        let minutes: Int? = rawTitle.flatMap { Rx("(?i)(\\d{1,3})\\s*(?:minutes|mins?)\\b").find($0).flatMap { Int($0.group(1)) } }
            ?? rawTitle.flatMap { Rx("(?i)(\\d{1,2})\\s*(?:hours?|hrs?)\\b").find($0).flatMap { Int($0.group(1)) }.map { $0 * 60 } }
        var end = first(f, END_KEYS).flatMap { Normalize.time($0) } ?? ""
        if first(f, END_KEYS).flatMap({ Normalize.time($0) }) == nil {
            end = ""
            if !start.isEmpty, let minutes, let st = SheetParser.parseTime(start) {
                end = LocalDate(2000, 1, 1).atTime(st).plusMinutes(minutes).time.clock12
            }
        }
        let cleanedTitle = rawTitle.map { Rx("^\\s*\\[[^\\]]*]\\s*").replace($0, "").trimmed }.flatMap { $0.count >= 3 ? $0 : nil }
        let subj = Rx("(?i)\\s*\\((?:reservation|booking|confirmation)[^)]*\\)").replace(Fallback.FWD.replace(m.subject, ""), "").trimmed
        let title = (cleanedTitle ?? subj).take(120)
        let moneyRx = Rx("(?i)([$€£¥₱]|\\b(?:usd|jpy|php|eur|gbp|twd|krw|yen|peso)\\b)")
        let costRaw = COST_KEYS.lazy.compactMap { f[$0] }.first { moneyRx.containsMatch(in: $0) && $0.contains(where: { $0.isNumber }) }
        let pplRx = Rx("^\\d{1,3}(?:\\s*(?:people|persons?|guests?|adults?|pax))?$", ignoreCase: true)
        let people = PEOPLE_KEYS.lazy.compactMap { f[$0] }.first { pplRx.matches($0) }.flatMap { Rx("\\d+").find($0)?.value }
        let customerBlock = ["name", "phone number", "email address", "email"].contains { f[$0] != nil }
        let place = first(f, PLACE_KEYS) ?? (customerBlock ? nil : f["address"])
        let notes = [people.map { "\($0) people" }, f["payment"].map { "Payment: \($0)" }, f["note"].flatMap { $0.count > 1 ? "Note: \($0)" : nil }, "From \(m.from)"]
            .compactMap { $0 }.joined(separator: " · ")
        let type: String
        if Rx("(?i)\\b(tour|sightseeing|guide|course)\\b").containsMatch(in: title + " " + t.take(400)) { type = "Tour" }
        else if Rx("(?i)\\b(dinner|lunch|breakfast|restaurant|table)\\b").containsMatch(in: title) { type = "Meal" }
        else { type = "Activity" }
        let row = EventRow(date: date, startTime: start, endTime: end, type: type, title: title, location: place ?? "", confirmation: id,
                           cost: costRaw ?? "", notes: notes, currency: Money.detect(costRaw), paid: paidDay((f["payment"] ?? "") + " " + t, m.date)).normalized(ref: m.date)
        return ParseResult([.event(row, emailId: m.id, source: "Email (rule-based)", notes: ["Read from the email's labelled lines: check before saving"])], "Labelled")
    }
}
