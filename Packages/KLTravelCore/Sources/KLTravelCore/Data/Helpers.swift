import Foundation

// Ports of the small Android data helpers: Trips, Changelog, Expiry, WebLink, Checklist, Budget, Split,
// TripSummary, SyncBadge, CardLayout, SetupLink, CalendarExport, GoogleUsage, SharedCheck, Versions.

public enum Versions { public static let TEMPLATE = "3.0" }

// MARK: Trips

public struct Trip: Hashable, Codable, Identifiable, Sendable {
    public var id: Int64, name: String, sheetUrl: String, lastSync: Int64
    public init(id: Int64, name: String, sheetUrl: String, lastSync: Int64 = 0) { self.id = id; self.name = name; self.sheetUrl = sheetUrl; self.lastSync = lastSync }
}

public enum Trips {
    public static let LEGACY_ID: Int64 = 1

    public static func encode(_ list: [Trip]) -> String {
        let a: [[String: Any]] = list.map { ["id": $0.id, "name": $0.name, "url": $0.sheetUrl, "sync": $0.lastSync] }
        return String(data: try! JSONSerialization.data(withJSONObject: a), encoding: .utf8)!
    }
    public static func decode(_ json: String) -> [Trip] {
        guard let a = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return [] }
        return a.map { o in
            Trip(id: (o["id"] as? NSNumber)?.int64Value ?? 0, name: o["name"] as? String ?? "",
                 sheetUrl: o["url"] as? String ?? "", lastSync: (o["sync"] as? NSNumber)?.int64Value ?? 0)
        }
    }
    public static func nextId(_ list: [Trip]) -> Int64 { (list.map { $0.id }.max() ?? 0) + 1 }
    public static func scopedId(_ tripId: Int64, _ id: String) -> String { tripId == LEGACY_ID ? id : "t\(tripId)_\(id)" }
    public static func legacy(_ url: String, _ lastSync: Int64) -> [Trip] {
        url.isBlank ? [] : [Trip(id: LEGACY_ID, name: "My trip", sheetUrl: url.trimmed, lastSync: lastSync)]
    }
    public static func changed(_ oldEvents: [EventEntity], _ newEvents: [EventEntity], _ oldHotels: [HotelEntity], _ newHotels: [HotelEntity]) -> Bool {
        Set(oldEvents) != Set(newEvents) || Set(oldHotels) != Set(newHotels)
    }
    public static func cleanName(_ name: String, _ existing: [Trip]) -> String { name.trimmed.ifBlank("Trip \(existing.count + 1)").take(40) }
}

public struct TripSpan: Hashable, Sendable { public let firstDate: String?, lastDate: String?, n: Int }

// MARK: Changelog

public struct ChangelogEntry: Hashable, Sendable { public let title: String, date: String, lines: [String] }

public enum Changelog {
    public static func parse(_ text: String) -> [ChangelogEntry] {
        var out: [ChangelogEntry] = [], title = "", date = "", lines: [String] = []
        func flush() { if !title.isEmpty { out.append(ChangelogEntry(title: title, date: date, lines: lines)) } }
        for raw in text.lines {
            var line = raw; while let l = line.last, l.isWhitespace { line.removeLast() }
            if line.hasPrefix("## ") {
                flush()
                let rest = String(line.dropFirst(3))
                if let r = rest.range(of: " - ") { title = String(rest[..<r.lowerBound]).trimmed; date = String(rest[r.upperBound...]).trimmed }
                else { title = rest.trimmed; date = "" }
                lines = []
            } else if !title.isEmpty && line.hasPrefix("- ") {
                lines.append(String(line.dropFirst(2)).trimmed)
            }
        }
        flush()
        return out
    }
}

// MARK: Vault + Expiry

public struct VaultDoc: Hashable, Codable, Identifiable, Sendable {
    public var id: String, label: String, name: String, mime: String, addedAt: Int64
    /// yyyy-MM-dd or "".
    public var expires: String
    public init(id: String, label: String, name: String, mime: String, addedAt: Int64, expires: String = "") {
        self.id = id; self.label = label; self.name = name; self.mime = mime; self.addedAt = addedAt; self.expires = expires
    }
    public var isPdf: Bool { mime == "application/pdf" }
    public static let LABELS = ["Passport", "Visa", "Ticket", "Insurance", "Other"]
    public static let MAX_BYTES: Int64 = 25 * 1024 * 1024
}

public enum Expiry {
    public enum Level: Int, Comparable, Sendable { case EXPIRED, URGENT, WARN
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue } }
    public struct Warning: Hashable, Sendable { public let doc: VaultDoc, level: Level, message: String }

    public static func parse(_ s: String) -> LocalDate? { LocalDate.parse(s.trimmed) }

    public static func check(_ docs: [VaultDoc], today: LocalDate, tripEnd: LocalDate?) -> [Warning] {
        let w: [Warning] = docs.compactMap { d in
            guard let exp = parse(d.expires) else { return nil }
            let days = LocalDate.daysBetween(today, exp)
            let passport = d.label.equalsIgnoreCase("Passport")
            let name = d.label
            if days < 0 { return Warning(doc: d, level: .EXPIRED, message: "\(name) expired on \(exp).") }
            if let te = tripEnd, exp < te { return Warning(doc: d, level: .URGENT, message: "\(name) expires on \(exp), before this trip ends (\(te)).") }
            if passport, let te = tripEnd, exp < te.plusMonths(6) {
                return Warning(doc: d, level: .URGENT, message: "Passport expires on \(exp), less than 6 months after this trip ends. Many countries refuse entry.")
            }
            if passport && exp < today.plusMonths(6) { return Warning(doc: d, level: .WARN, message: "Passport expires on \(exp), in \(days) days. Renew before booking travel.") }
            if !passport && days <= 30 { return Warning(doc: d, level: .WARN, message: "\(name) expires on \(exp), in \(days) days.") }
            return nil
        }
        return w.stableSorted { $0.level < $1.level }
    }
}

// MARK: WebLink

public enum WebLink {
    public static let BASE = "https://poleman16ft-dev.github.io/KLTravel/"
    private static let SHEET_ID = Rx("^[A-Za-z0-9_-]{20,}$")
    /// URLEncoder.encode(s, "UTF-8") with "+" -> "%20".
    public static func enc(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"))
        allowed.insert(charactersIn: ".-*_")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
    public static func url(_ sheetId: String?, _ tripName: String, from: String = "") -> String? {
        guard let id = sheetId?.trimmed, SHEET_ID.matches(id) else { return nil }
        var s = BASE + "?s=" + id
        let t = tripName.trimmed.take(80); if !t.isEmpty { s += "&t=" + enc(t) }
        let f = from.trimmed.take(40); if !f.isEmpty { s += "&f=" + enc(f) }
        return s
    }
    public static func message(_ url: String, _ tripName: String, from: String = "") -> String {
        (from.isNotBlank ? "\(from.trimmed) shared " : "Here's ") + tripName.ifBlank("the trip").trimmed +
            (from.isNotBlank ? " with you" : "") + ". Open it in any browser, no app needed. It always shows the latest plan:\n\(url)"
    }
}

// MARK: Checklist

public struct CheckItem: Hashable, Codable, Sendable {
    public var text: String, done: Bool
    public init(_ text: String, done: Bool = false) { self.text = text; self.done = done }
}

public enum Checklist {
    public static let PREFIX = "checklist_"
    public static func key(_ tripId: Int64) -> String { "\(PREFIX)\(tripId)" }
    public static let STARTER = ["Passport / ID", "Visa or entry forms", "Travel insurance", "Phone charger", "Power adapter",
                                 "Medications", "Toiletries", "Clothes for each day", "Cash in local currency", "Download offline maps",
                                 "Tell the bank you're travelling", "Check in online"]
    public static func encode(_ items: [CheckItem]) -> String {
        let a: [[String: Any]] = items.map { ["t": $0.text, "d": $0.done] }
        return String(data: try! JSONSerialization.data(withJSONObject: a), encoding: .utf8)!
    }
    public static func decode(_ s: String?) -> [CheckItem] {
        guard let a = (try? JSONSerialization.jsonObject(with: Data((s ?? "[]").utf8))) as? [[String: Any]] else { return [] }
        return a.map { CheckItem($0["t"] as? String ?? "", done: ($0["d"] as? NSNumber)?.boolValue ?? false) }.filter { $0.text.isNotBlank }
    }
    public static func withStarter(_ items: [CheckItem]) -> [CheckItem] {
        let have = Set(items.map { $0.text.lowercased() })
        return items + STARTER.filter { !have.contains($0.lowercased()) }.map { CheckItem($0) }
    }
}

// MARK: Budget + Split

public enum Budget {
    public static let CATEGORIES = ["Food", "Transport", "Lodging", "Activity", "Shopping", "Other"]

    public static func categoryFor(_ type: String, flight: String = "") -> String {
        let t = type.lowercased()
        if flight.isNotBlank || Categories.isTransportType(t) { return "Transport" }
        if t.contains("lodg") || t.contains("hotel") || t.contains("stay") { return "Lodging" }
        if ["meal", "food", "restaurant", "dinner", "lunch", "breakfast", "brunch", "cafe"].contains(where: { t.contains($0) }) { return "Food" }
        if ["activity", "tour", "event", "wedding", "museum", "show", "ticket"].contains(where: { t.contains($0) }) { return "Activity" }
        return "Other"
    }

    /// Keys in first-seen order (Kotlin linkedMapOf).
    public static func plannedByCategory(_ events: [EventEntity], _ hotels: [HotelEntity],
                                         toUsd: (Double, String, String) -> Double? = { a, _, _ in a }) -> [(String, Double)] {
        var keys: [String] = [], m: [String: Double] = [:]
        func add(_ k: String, _ v: Double) { if m[k] == nil { keys.append(k) }; m[k, default: 0] += v }
        for e in events { if let c = e.cost, c > 0, let u = toUsd(c, e.currency, e.paid) { add(categoryFor(e.type, flight: e.flight), u) } }
        for h in hotels { if let c = h.cost, c > 0, let u = toUsd(c, h.currency, h.paid) { add("Lodging", u) } }
        return keys.map { ($0, m[$0]!) }
    }

    public struct Row: Hashable, Sendable { public let category: String, planned: Double, spent: Double; public var left: Double { planned - spent } }

    public static func compare(_ planned: [(String, Double)], _ expenses: [ExpenseEntity]) -> [Row] {
        var spentKeys: [String] = [], spent: [String: Double] = [:]
        for e in expenses { if spent[e.category] == nil { spentKeys.append(e.category) }; spent[e.category, default: 0] += e.amount }
        let p = Dictionary(planned, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>(), all: [String] = []
        for k in CATEGORIES + planned.map({ $0.0 }) + spentKeys where seen.insert(k).inserted { all.append(k) }
        return all.map { Row(category: $0, planned: p[$0] ?? 0, spent: spent[$0] ?? 0) }.filter { $0.planned > 0 || $0.spent > 0 }
    }

    public static func byDay(_ expenses: [ExpenseEntity]) -> [(String, Double)] {
        var keys: [String] = [], m: [String: Double] = [:]
        for e in expenses { if m[e.date] == nil { keys.append(e.date) }; m[e.date, default: 0] += e.amount }
        return keys.map { ($0, m[$0]!) }.stableSorted { $0.0 > $1.0 }
    }
}

public enum Split {
    public static let PREFIX = "travellers_"
    public static func key(_ tripId: Int64) -> String { "\(PREFIX)\(tripId)" }

    public static func parseNames(_ s: String) -> [String] {
        var seen = Set<String>()
        return s.split(separator: ",", omittingEmptySubsequences: false).map { String($0).trimmed }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    static func round2(_ v: Double) -> Double { (v * 100).rounded(.toNearestOrAwayFromZero) / 100 }

    /// Kotlin round() is half-even; use that to match exactly.
    static func kRound2(_ v: Double) -> Double { (v * 100).rounded(.toNearestOrEven) / 100 }

    public static func balances(_ expenses: [ExpenseEntity], _ people: [String]) -> [String: Double] {
        guard let first = people.first else { return [:] }
        var bal: [String: Double] = [:]; for p in people { bal[p] = 0 }
        for e in expenses {
            let payer = people.first { $0.equalsIgnoreCase(e.paidBy) } ?? first
            let share = e.amount / Double(people.count)
            bal[payer]! += e.amount
            for p in people { bal[p]! -= share }
        }
        return bal.mapValues { kRound2($0) }
    }

    public struct Transfer: Hashable, Sendable { public let from: String, to: String, amount: Double }

    /// [order] keeps the people order for ties (Kotlin maps keep insertion order).
    public static func settle(_ balances: [String: Double], order: [String]? = nil) -> [Transfer] {
        let names = order ?? balances.keys.sorted()
        var owe = names.compactMap { n in balances[n].flatMap { $0 < -0.005 ? (n, -$0) : nil } }.stableSorted { $0.1 > $1.1 }
        var get = names.compactMap { n in balances[n].flatMap { $0 > 0.005 ? (n, $0) : nil } }.stableSorted { $0.1 > $1.1 }
        var out: [Transfer] = [], i = 0, j = 0
        while i < owe.count && j < get.count {
            let amt = min(owe[i].1, get[j].1)
            if amt >= 0.01 { out.append(Transfer(from: owe[i].0, to: get[j].0, amount: kRound2(amt))) }
            owe[i].1 -= amt; get[j].1 -= amt
            if abs(owe[i].1) < 0.005 { i += 1 }
            if abs(get[j].1) < 0.005 { j += 1 }
        }
        return out
    }
}

// MARK: TripSummary + SyncBadge

public enum TripSummary {
    public static func text(_ tripName: String, _ items: [TripItem], includeNotes: Bool = true) -> String {
        var s = tripName.ifBlank("Trip") + "\n"
        if items.isEmpty { return s + "(nothing planned yet)" }
        var order: [LocalDate] = [], groups: [LocalDate: [TripItem]] = [:]
        for i in items.stableSorted(by: { $0.sortKey < $1.sortKey }) { if groups[i.date] == nil { order.append(i.date) }; groups[i.date, default: []].append(i) }
        for date in order {
            s += "\n" + Fmt.dayHeadingShort(date) + "\n"
            for i in groups[date]! {
                let time = i.start.map { Fmt.clock($0) } ?? "All day"
                let end = i.end.map { " – " + Fmt.clock($0) } ?? ""
                s += "  \(time)\(end)  \(i.title)\n"
                var seen = Set<String>()
                let where_ = [i.location, i.address].filter { $0.isNotBlank && seen.insert($0).inserted }.joined(separator: ", ")
                if where_.isNotBlank && where_ != i.title { s += "      \(where_)\n" }
                var bits: [String] = []
                if i.flight.isNotBlank && !i.title.containsIgnoreCase(i.flight) { bits.append("Flight \(i.flight)") }
                if i.seat.isNotBlank { bits.append("Seat \(i.seat)") }
                if i.confirmation.isNotBlank { bits.append("Conf. \(i.confirmation)") }
                if !bits.isEmpty { s += "      " + bits.joined(separator: " · ") + "\n" }
                if includeNotes && i.notes.isNotBlank { s += "      Note: \(i.notes.replacingOccurrences(of: "\n", with: " "))\n" }
            }
        }
        return s + "\nSent from KL Travel"
    }
}

public extension Fmt {
    /// "EEE, MMM d, yyyy" -> "Sat, Mar 14, 2026".
    static func dayHeadingShort(_ d: LocalDate) -> String { "\(shortDay(d)), \(d.year)" }
}

public enum SyncBadge {
    public static func text(lastSync: LocalDateTime?, now: LocalDateTime, online: Bool, staleAfterHours: Int = 12) -> String? {
        let agoS = lastSync.map { ago(minutes: LocalDateTime.minutesBetween($0, now)) }
        if !online { return agoS == nil ? "Offline · not synced yet" : "Offline · showing what was synced \(agoS!)" }
        guard let ls = lastSync else { return nil }
        if LocalDateTime.minutesBetween(ls, now) / 60 >= staleAfterHours { return "Last synced \(agoS!) · tap sync to refresh" }
        return nil
    }
    public static func ago(minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 1 { return "just now" }
        if m < 60 { return "\(m)m ago" }
        if m < 60 * 24 { return "\(m / 60)h ago" }
        return "\(m / (60 * 24))d ago"
    }
}

// MARK: CardLayout

public enum CardField: String, CaseIterable, Sendable {
    case LOCATION, TRANSPORT, DETAILS, ADDRESS, PHONE, NOTE
    public var label: String {
        switch self {
        case .LOCATION: "Location"; case .TRANSPORT: "Planned transport"; case .DETAILS: "Flight, seat and booking details"
        case .ADDRESS: "Address"; case .PHONE: "Phone"; case .NOTE: "Note"
        }
    }
}
public struct CardSlot: Hashable, Sendable { public var field: CardField, enabled: Bool; public init(_ f: CardField, _ e: Bool) { field = f; enabled = e } }
public struct CardLine: Hashable, Sendable { public let field: CardField, text: String }

public enum CardLayout {
    public static let DEFAULT: [CardSlot] = [CardSlot(.LOCATION, true), CardSlot(.TRANSPORT, true), CardSlot(.DETAILS, true),
                                             CardSlot(.ADDRESS, false), CardSlot(.PHONE, false), CardSlot(.NOTE, false)]
    public static func encode(_ slots: [CardSlot]) -> String { slots.map { "\($0.field.rawValue):\($0.enabled ? 1 : 0)" }.joined(separator: ",") }
    public static func decode(_ s: String?) -> [CardSlot] {
        guard let s, s.isNotBlank else { return DEFAULT }
        var seen = Set<CardField>(), out: [CardSlot] = []
        for part in s.split(separator: ",", omittingEmptySubsequences: false).map(String.init) {
            let p = part.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            let n = p.getOrNil(0) ?? "", v = p.getOrNil(1) ?? ""
            guard let f = CardField(rawValue: n.trimmed), seen.insert(f).inserted else { continue }
            out.append(CardSlot(f, v.trimmed != "0"))
        }
        for d in DEFAULT where !seen.contains(d.field) { out.append(d) }
        return out
    }
    public static func move(_ slots: [CardSlot], _ index: Int, _ delta: Int) -> [CardSlot] {
        let to = index + delta
        guard slots.indices.contains(index), slots.indices.contains(to) else { return slots }
        var m = slots; let x = m.remove(at: index); m.insert(x, at: to); return m
    }
    public static func toggle(_ slots: [CardSlot], _ index: Int) -> [CardSlot] {
        slots.enumerated().map { $0.offset == index ? CardSlot($0.element.field, !$0.element.enabled) : $0.element }
    }
    public static func lines(_ item: TripItem, details: String, _ slots: [CardSlot]) -> [CardLine] {
        func text(_ f: CardField) -> String {
            switch f {
            case .LOCATION: item.location; case .TRANSPORT: item.transport; case .DETAILS: details
            case .ADDRESS: item.address; case .PHONE: item.phone; case .NOTE: item.notes
            }
        }
        let on = slots.filter { $0.enabled }
        var out: [CardLine] = [], i = 0
        while i < on.count {
            let f = on[i].field, t = text(f).trimmed
            if f == .LOCATION && on.getOrNil(i + 1)?.field == .TRANSPORT {
                let joined = [t, text(.TRANSPORT).trimmed].filter { $0.isNotBlank }.joined(separator: " · ")
                if joined.isNotBlank { out.append(CardLine(field: .LOCATION, text: joined)) }
                i += 2; continue
            }
            if t.isNotBlank { out.append(CardLine(field: f, text: t)) }
            i += 1
        }
        return out
    }
}

// MARK: SetupLink

public enum SetupLink {
    public static let FLIGHT_PROVIDERS: Set<String> = ["aerodatabox", "aviationstack"]
    public static var LOUNGE_CODES: [LoungeProgram] { LoungeProgram.allCases.filter { $0 != .BUSINESS_TICKET } }

    public struct Parsed: Hashable, Sendable {
        public var mapsKey: String?, flightProvider: String?, flightKey: String?, currency: String?
        public var lounges: Set<LoungeProgram> = [], tripName: String?, sheetUrl: String?, skipped: [String] = []
        public var isEmpty: Bool { mapsKey == nil && flightKey == nil && currency == nil && lounges.isEmpty && sheetUrl == nil }
        public func lines() -> [String] {
            var l: [String] = []
            if let k = mapsKey { l.append("Google Maps key ••••\(k.takeLast(4))") }
            if let k = flightKey { l.append("Flight updates: \(flightProvider == "aviationstack" ? "aviationstack" : "AeroDataBox") key ••••\(k.takeLast(4))") }
            if let c = currency { l.append("Default currency: \(c)") }
            if !lounges.isEmpty { l.append("Lounge access: " + LoungeProgram.allCases.filter { lounges.contains($0) }.map { $0.label }.joined(separator: ", ")) }
            if sheetUrl != nil { l.append("Trip: \(tripName ?? "My trip") (its Google Sheet)") }
            return l
        }
    }

    private static let LINK = Rx("kltravel://setup\\?[^\\s<>\"'`)\\]]+", ignoreCase: true)
    public static func find(_ text: String) -> String? { LINK.find(text)?.value }

    public static func mapsKeyOk(_ k: String) -> Bool { Rx("AIza[0-9A-Za-z_-]{30,40}").matches(k) }

    public static func parse(_ text: String) -> Parsed? {
        guard let link = find(text) else { return nil }
        var q: [String: String] = [:]
        for kv in link.substringAfter("?").split(separator: "&", omittingEmptySubsequences: false).map(String.init) {
            let k = kv.substringBefore("=").trimmed.lowercased()
            let raw = kv.substringAfter("=", missing: "").replacingOccurrences(of: "+", with: " ")
            let v = (raw.removingPercentEncoding ?? "").trimmed
            if !k.isEmpty && !v.isEmpty { q[k] = v }
        }
        var skipped: [String] = []
        var maps: String? = nil
        if let m = q["maps"] { if mapsKeyOk(m) { maps = m } else { skipped.append("Maps key (doesn't look like a Google key)") } }
        var provider: String? = nil
        if let f = q["flight"]?.lowercased() { if FLIGHT_PROVIDERS.contains(f) { provider = f } else { skipped.append("flight provider \"\(f)\"") } }
        var flightKey: String? = nil
        if let fk = q["flightkey"] { if fk.count >= 16 && !fk.contains(" ") { flightKey = fk } else { skipped.append("flight key") } }
        var currency: String? = nil
        if let c = q["currency"]?.uppercased() { if Rx("[A-Z]{3}").matches(c) { currency = c } else { skipped.append("currency \"\(c)\"") } }
        var lounges = Set<LoungeProgram>()
        if let ls = q["lounges"] {
            for c in ls.split(separator: ",", omittingEmptySubsequences: false).map(String.init) {
                if let l = LoungeProgram.decode(c.trimmed.uppercased()).first, LOUNGE_CODES.contains(l) { lounges.insert(l) }
                else if c.isNotBlank { skipped.append("lounge \"\(c.trimmed)\"") }
            }
        }
        var sheet: String? = nil
        if let s = q["sheet"] { if Rx("docs\\.google\\.com/spreadsheets/d/[A-Za-z0-9_-]{20,}").containsMatch(in: s) { sheet = s } else { skipped.append("trip sheet link") } }
        let trip = sheet != nil ? q["trip"]?.take(60) : nil
        return Parsed(mapsKey: maps, flightProvider: provider ?? (flightKey != nil ? "aerodatabox" : nil), flightKey: flightKey,
                      currency: currency, lounges: lounges, tripName: trip, sheetUrl: sheet, skipped: skipped)
    }
}

// MARK: CalendarExport

public enum CalendarExport {
    public struct Event: Hashable, Sendable {
        public let title: String, start: LocalDateTime?, end: LocalDateTime?, date: LocalDate, location: String, description: String
    }
    public static func event(_ i: TripItem) -> Event {
        let start = i.start
        let end: LocalDateTime? = { if let e = i.end, start == nil || e > start! { return e }; return start?.plusHours(1) }()
        var d: [String] = []
        if i.flight.isNotBlank { d.append("Flight \(i.flight)") }
        if i.seat.isNotBlank { d.append("Seat \(i.seat)") }
        if i.confirmation.isNotBlank { d.append("Confirmation \(i.confirmation)") }
        if i.phone.isNotBlank { d.append("Phone \(i.phone)") }
        if i.notes.isNotBlank { d.append(i.notes) }
        return Event(title: i.title, start: start, end: end, date: i.date, location: i.address.ifBlank(i.location), description: d.joined(separator: "\n"))
    }
    static func dt(_ t: LocalDateTime) -> String { String(format: "%04d%02d%02dT%02d%02d00", t.date.year, t.date.month, t.date.day, t.time.hour, t.time.minute) }
    static func d(_ t: LocalDate) -> String { String(format: "%04d%02d%02d", t.year, t.month, t.day) }

    public static func ics(_ tripName: String, _ items: [TripItem], now: Date = Date()) -> String {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let p = c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let stamp = String(format: "%04d%02d%02dT%02d%02d%02dZ", p.year!, p.month!, p.day!, p.hour!, p.minute!, p.second!)
        var sb = ""
        func line(_ s: String) { sb += fold(s) + "\r\n" }
        line("BEGIN:VCALENDAR"); line("VERSION:2.0"); line("PRODID:-//KL Ventures//KL Travel//EN")
        line("CALSCALE:GREGORIAN"); line("X-WR-CALNAME:\(esc(tripName.ifBlank("Trip")))")
        for i in items.stableSorted(by: { $0.sortKey < $1.sortKey }) {
            let e = event(i)
            line("BEGIN:VEVENT"); line("UID:\(i.id)@kltravel"); line("DTSTAMP:\(stamp)")
            if let s = e.start { line("DTSTART:\(dt(s))"); line("DTEND:\(dt(e.end ?? s.plusHours(1)))") }
            else { line("DTSTART;VALUE=DATE:\(d(e.date))"); line("DTEND;VALUE=DATE:\(d(e.date.plusDays(1)))") }
            line("SUMMARY:\(esc(e.title))")
            if e.location.isNotBlank { line("LOCATION:\(esc(e.location))") }
            if e.description.isNotBlank { line("DESCRIPTION:\(esc(e.description))") }
            line("END:VEVENT")
        }
        line("END:VCALENDAR")
        return sb
    }
    public static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "\\n")
    }
    public static func fold(_ s: String) -> String {
        if s.utf8.count <= 75 { return s }
        var out = "", count = 0
        for ch in s.unicodeScalars {
            let n = String(ch).utf8.count
            if count + n > 75 { out += "\r\n "; count = 1 }
            out.unicodeScalars.append(ch); count += n
        }
        return out
    }
}

// MARK: GoogleUsage + RouteThrottle + SharedCheck (storage-agnostic: the app passes its key-value store)

public protocol KeyValueStore: AnyObject {
    func getStr(_ k: String) -> String?
    func putStr(_ k: String, _ v: String)
    func getInt(_ k: String, _ def: Int) -> Int
    func putInt(_ k: String, _ v: Int)
    func getLong(_ k: String) -> Int64
    func putLong(_ k: String, _ v: Int64)
}

public final class MemoryStore: KeyValueStore, @unchecked Sendable {
    public var m: [String: Any] = [:]
    public init() {}
    public func getStr(_ k: String) -> String? { m[k] as? String }
    public func putStr(_ k: String, _ v: String) { m[k] = v }
    public func getInt(_ k: String, _ def: Int) -> Int { m[k] as? Int ?? def }
    public func putInt(_ k: String, _ v: Int) { m[k] = v }
    public func getLong(_ k: String) -> Int64 { m[k] as? Int64 ?? 0 }
    public func putLong(_ k: String, _ v: Int64) { m[k] = v }
}

public enum GoogleApi: String, CaseIterable, Sendable {
    case ROUTES = "routes", PLACES = "places", MAPS = "maps"
    public var id: String { rawValue }
    public var label: String {
        switch self { case .ROUTES: "Routes (travel time, leave-by)"; case .PLACES: "Places (lounges, lodging photos)"; case .MAPS: "Map loads (route and lounge maps)" }
    }
    public var defaultCap: Int { switch self { case .ROUTES: 3000; case .PLACES: 1000; case .MAPS: 3000 } }
    public var freeNote: String {
        switch self {
        case .ROUTES: "Google's free allowance is 5,000 a month with live traffic, 10,000 without"
        case .PLACES: "free allowance is 5,000 a month"
        case .MAPS: "free allowance is 10,000 a month"
        }
    }
}

public enum GoogleUsage {
    public struct LimitReached: Error, LocalizedError {
        public let api: GoogleApi, cap: Int
        public var errorDescription: String? { "Monthly \(api.label.substringBefore(" (")) limit reached (\(cap)). Raise it in Travel settings > Google usage if you want more." }
    }
    public static func monthString(_ d: LocalDate = .now()) -> String { String(format: "%04d-%02d", d.year, d.month) }
    public static func used(_ p: KeyValueStore, _ api: GoogleApi, month: String = monthString()) -> Int {
        p.getStr("gu_\(api.id)_month") == month ? p.getInt("gu_\(api.id)_n", 0) : 0
    }
    public static func cap(_ p: KeyValueStore, _ api: GoogleApi) -> Int { max(0, p.getInt("gu_\(api.id)_cap", api.defaultCap)) }
    public static func setCap(_ p: KeyValueStore, _ api: GoogleApi, _ v: Int) { p.putInt("gu_\(api.id)_cap", max(0, v)) }
    public static func tryUse(_ p: KeyValueStore, _ api: GoogleApi, month: String = monthString()) -> Bool {
        let n = used(p, api, month: month)
        if n >= cap(p, api) { return false }
        p.putStr("gu_\(api.id)_month", month); p.putInt("gu_\(api.id)_n", n + 1)
        return true
    }
    public static func require(_ p: KeyValueStore, _ api: GoogleApi) throws { if !tryUse(p, api) { throw LimitReached(api: api, cap: cap(p, api)) } }
}

public enum RouteThrottle {
    public static func intervalMin(_ minsToStart: Int64) -> Int { minsToStart > 180 ? 60 : minsToStart > 90 ? 30 : 15 }
    public static func due(_ minsToStart: Int64, lastCheckMs: Int64, nowMs: Int64) -> Bool {
        lastCheckMs <= 0 || nowMs - lastCheckMs >= Int64(intervalMin(minsToStart)) * 60_000 - 60_000
    }
}

public enum SharedCheck {
    public static let DEFAULT_MIN = 3
    public static let OPTIONS = [3, 15, 30, 60, 360, 720, 1440]
    /// iOS background refresh is no more frequent than Android's ~15 minutes (and usually less).
    public static let BACKGROUND_FLOOR_MIN = 15
    public static func normalize(_ min: Int) -> Int { OPTIONS.min { abs($0 - min) < abs($1 - min) } ?? DEFAULT_MIN }
    public static func label(_ min: Int) -> String {
        switch min { case 60: "Every hour"; case 1440: "Once a day"; case 61...1439: "Every \(min / 60) hours"; default: "Every \(min) min" }
    }
    public static func explain(_ min: Int) -> String {
        min < BACKGROUND_FLOOR_MIN
            ? "While the app is open: \(label(min).lowercased()). In the background iOS allows about every \(BACKGROUND_FLOOR_MIN) min at most, so that's as often as it checks (and notifies you) then. Opening the app or pulling down on the Timeline always checks right away."
            : "\(label(min)), both while the app is open and in the background (you get a notification when something changes). Opening the app or pulling down on the Timeline always checks right away."
    }
    static let LAST_BG = "sharedBgLast"
    public static func backgroundDue(_ p: KeyValueStore, sharedCheckMin: Int, now: Int64) -> Bool {
        now - p.getLong(LAST_BG) >= Int64(max(sharedCheckMin, BACKGROUND_FLOOR_MIN)) * 60_000 - 60_000
    }
    public static func markBackground(_ p: KeyValueStore, now: Int64) { p.putLong(LAST_BG, now) }
}
