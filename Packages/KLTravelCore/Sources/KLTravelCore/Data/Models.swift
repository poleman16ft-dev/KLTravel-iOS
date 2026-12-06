import Foundation

// Port of data/Models.kt (Android 5.15.0).

public struct EventEntity: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var date: String            // ISO yyyy-MM-dd
    public var startTime: String?      // ISO HH:mm or nil
    public var endTime: String?
    public var type: String
    public var title: String
    public var location: String
    public var address: String
    public var flight: String
    public var confirmation: String
    public var cost: Double?
    public var transport: String
    public var notes: String
    public var seat: String = ""
    public var aircraft: String = ""
    public var cabin: String = ""
    public var tripId: Int64 = 1
    /// 5.11.0: the cost's currency ("JPY"); "" = the "Show costs in" currency.
    public var currency: String = ""
    /// 5.11.0: the day it was paid (ISO); "" = not paid yet, so it's converted at today's rate.
    public var paid: String = ""
    /// 5.12.0: "Skipped" = the group didn't do it.
    public var status: String = ""

    public init(id: String, date: String, startTime: String?, endTime: String?, type: String, title: String, location: String,
                address: String, flight: String, confirmation: String, cost: Double?, transport: String, notes: String,
                seat: String = "", aircraft: String = "", cabin: String = "", tripId: Int64 = 1, currency: String = "",
                paid: String = "", status: String = "") {
        self.id = id; self.date = date; self.startTime = startTime; self.endTime = endTime; self.type = type; self.title = title
        self.location = location; self.address = address; self.flight = flight; self.confirmation = confirmation; self.cost = cost
        self.transport = transport; self.notes = notes; self.seat = seat; self.aircraft = aircraft; self.cabin = cabin
        self.tripId = tripId; self.currency = currency; self.paid = paid; self.status = status
    }
}

public struct HotelEntity: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var address: String
    public var checkInDate: String
    public var checkInTime: String?
    public var checkOutDate: String
    public var checkOutTime: String?
    public var confirmation: String
    public var phone: String
    public var cost: Double?
    public var notes: String
    public var tripId: Int64 = 1
    public var website: String = ""
    public var currency: String = ""
    public var paid: String = ""

    public init(id: String, name: String, address: String, checkInDate: String, checkInTime: String?, checkOutDate: String,
                checkOutTime: String?, confirmation: String, phone: String, cost: Double?, notes: String, tripId: Int64 = 1,
                website: String = "", currency: String = "", paid: String = "") {
        self.id = id; self.name = name; self.address = address; self.checkInDate = checkInDate; self.checkInTime = checkInTime
        self.checkOutDate = checkOutDate; self.checkOutTime = checkOutTime; self.confirmation = confirmation; self.phone = phone
        self.cost = cost; self.notes = notes; self.tripId = tripId; self.website = website; self.currency = currency; self.paid = paid
    }
}

public struct ExpenseEntity: Codable, Hashable, Identifiable, Sendable {
    public var id: Int64 = 0
    public var date: String
    public var category: String
    /// Always USD.
    public var amount: Double
    public var note: String
    public var tripId: Int64 = 1
    /// Receipt photo kept inside the app, or "".
    public var receiptPath: String = ""
    /// What the receipt was actually in (amount above is always USD).
    public var currency: String = "USD"
    /// Amount in [currency]; 0 when the expense was typed in as USD.
    public var originalAmount: Double = 0
    /// Who paid, for splitting costs; "" = the first traveller.
    public var paidBy: String = ""

    public init(id: Int64 = 0, date: String, category: String, amount: Double, note: String, tripId: Int64 = 1,
                receiptPath: String = "", currency: String = "USD", originalAmount: Double = 0, paidBy: String = "") {
        self.id = id; self.date = date; self.category = category; self.amount = amount; self.note = note; self.tripId = tripId
        self.receiptPath = receiptPath; self.currency = currency; self.originalAmount = originalAmount; self.paidBy = paidBy
    }
}

public enum ItemKind: String, Codable, Sendable { case EVENT, FLIGHT, HOTEL_IN, HOTEL_OUT }

/// One row on the timeline: a sheet event, or a hotel check-in / check-out.
public struct TripItem: Hashable, Identifiable, Sendable {
    public var id: String
    public var kind: ItemKind
    public var type: String
    public var title: String
    public var location: String
    public var address: String
    public var date: LocalDate
    public var start: LocalDateTime?
    public var end: LocalDateTime?
    public var flight: String
    public var confirmation: String
    public var phone: String
    public var cost: Double?
    public var transport: String
    public var notes: String
    public var seat: String = ""
    public var aircraft: String = ""
    public var cabin: String = ""
    public var website: String = ""
    public var currency: String = ""
    public var paid: String = ""
    /// 5.12.0: "Skipped" = "Didn't do it".
    public var status: String = ""

    public init(id: String, kind: ItemKind, type: String, title: String, location: String, address: String, date: LocalDate,
                start: LocalDateTime?, end: LocalDateTime?, flight: String, confirmation: String, phone: String, cost: Double?,
                transport: String, notes: String, seat: String = "", aircraft: String = "", cabin: String = "", website: String = "",
                currency: String = "", paid: String = "", status: String = "") {
        self.id = id; self.kind = kind; self.type = type; self.title = title; self.location = location; self.address = address
        self.date = date; self.start = start; self.end = end; self.flight = flight; self.confirmation = confirmation
        self.phone = phone; self.cost = cost; self.transport = transport; self.notes = notes; self.seat = seat
        self.aircraft = aircraft; self.cabin = cabin; self.website = website; self.currency = currency; self.paid = paid; self.status = status
    }

    public var skipped: Bool { status.equalsIgnoreCase("Skipped") }
    /// 5.12.0: when it's over -- its end, else an hour after it starts, else the end of its day.
    public var endKey: LocalDateTime {
        if let e = end, start == nil || !(e < start!) { return e }
        if let s = start { return s.plusHours(1) }
        return date.atTime(23, 59)
    }
    public var sortKey: LocalDateTime { start ?? date.atTime(LocalTime.MIN) }
    public var isFlight: Bool { kind == .FLIGHT }
    public var needsTravel: Bool { kind != .HOTEL_OUT && address.isNotBlank }
    /// A checkout etc.: no route card, but still a plain Directions button.
    public var wantsDirectionsButton: Bool { !needsTravel && address.isNotBlank }
}

public enum TripBuilder {
    private static func mentions(_ events: [EventEntity], _ words: String...) -> Set<String> {
        Set(events.filter { e in words.contains { e.title.containsIgnoreCase($0) } }.map { $0.date })
    }

    /// 5.14.1: with no check-in time, check-in is 3:00 PM unless a flight lands that day later than that: then an hour after
    /// landing (rounded up to the quarter hour, by 11:59 PM).
    public static func lateCheckIn(_ items: [TripItem], _ day: LocalDate) -> LocalDateTime {
        let def = day.atTime(15, 0)
        let landing = items.filter { $0.isFlight && $0.start != nil }.compactMap { f -> LocalDateTime? in
            if let e = f.end { return (e.toLocalDate() == day && e > f.start!) ? e : nil }
            guard let (t, d) = Layovers.arrivalFromNotes(f.notes, f.date) else { return nil }
            let at = (d ?? f.date).atTime(t)
            return (at.toLocalDate() == day && (d != nil || at > f.start!)) ? at : nil
        }.max()
        guard let landing, landing > def else { return def }
        let plus = landing.plusHours(1)
        let rounded = plus.withMinute(0).plusMinutes(((plus.time.minute + 14) / 15) * 15)
        return rounded.toLocalDate() == day ? rounded : day.atTime(23, 59)
    }

    public static func build(_ events: [EventEntity], _ hotels: [HotelEntity], airportBufferMin: Int = MIN_AIRPORT_MIN,
                             travel: (TripItem, TripItem) -> Travel? = { _, _ in nil }, adjustCheckouts: Bool = true) -> [TripItem] {
        var out: [TripItem] = []
        for e in events {
            guard let d = LocalDate.parse(e.date) else { continue }
            let st = e.startTime.flatMap(LocalTime.parse).map { d.atTime($0) }
            let en = e.endTime.flatMap(LocalTime.parse).map { d.atTime($0) }
            let isFlight = e.type.equalsIgnoreCase("Flight") || e.flight.isNotBlank
            out.append(TripItem(
                id: e.id, kind: isFlight ? .FLIGHT : .EVENT, type: isFlight ? "Flight" : e.type.ifBlank("Event"),
                title: e.title, location: e.location, address: e.address, date: d, start: st, end: en, flight: e.flight,
                confirmation: e.confirmation, phone: "", cost: e.cost, transport: e.transport, notes: e.notes,
                seat: e.seat, aircraft: e.aircraft, cabin: e.cabin, currency: e.currency, paid: e.paid, status: e.status))
        }
        let inDays = mentions(events, "check-in", "check in")
        let outDays = mentions(events, "check-out", "check out")
        for h in hotels {
            guard let inD = LocalDate.parse(h.checkInDate), let outD = LocalDate.parse(h.checkOutDate) else { continue }
            if !inDays.contains(h.checkInDate) {
                let start = h.checkInTime.flatMap(LocalTime.parse).map { inD.atTime($0) } ?? lateCheckIn(out, inD)
                out.append(TripItem(id: h.id + "_in", kind: .HOTEL_IN, type: "Lodging", title: "Check in: \(h.name)",
                                    location: h.name, address: h.address, date: inD, start: start, end: nil, flight: "",
                                    confirmation: h.confirmation, phone: h.phone, cost: nil, transport: "", notes: h.notes, website: h.website))
            }
            if !outDays.contains(h.checkOutDate) {
                let t = LocalTime.parse(h.checkOutTime ?? "12:00") ?? LocalTime(12, 0)
                out.append(TripItem(id: h.id + "_out", kind: .HOTEL_OUT, type: "Lodging", title: "Check out: \(h.name)",
                                    location: h.name, address: h.address, date: outD, start: outD.atTime(t), end: nil, flight: "",
                                    confirmation: h.confirmation, phone: h.phone, cost: nil, transport: "", notes: h.notes, website: h.website))
            }
        }
        let sorted = out.stableSorted { $0.sortKey < $1.sortKey }
        return adjustCheckouts ? checkOutBeforeFlights(sorted, airportBufferMin: airportBufferMin, travel: travel).stableSorted { $0.sortKey < $1.sortKey } : sorted
    }

    /// Travel time used when the real one isn't known yet.
    public static let ESTIMATE_TRAVEL_MIN = 60
    /// "At least 2 hours at the airport before departure."
    public static let MIN_AIRPORT_MIN = 120

    public struct Travel: Hashable, Sendable { public let seconds: Int; public let mode: String
        public init(seconds: Int, mode: String) { self.seconds = seconds; self.mode = mode } }

    /// The check-outs that need moving: (check-out, the first flight that day leaving before check-out time).
    public static func checkoutFlightPairs(_ items: [TripItem]) -> [(TripItem, TripItem)] {
        items.compactMap { i in
            guard i.kind == .HOTEL_OUT, let out = i.start else { return nil }
            let f = items.filter { $0.isFlight && $0.date == i.date && $0.start != nil && $0.start! < out }.min { $0.start! < $1.start! }
            return f.map { (i, $0) }
        }
    }

    public static func minutesText(_ min: Int) -> String {
        if min < 60 { return "\(min) min" }
        if min % 60 == 0 { return "\(min / 60) h" }
        return "\(min / 60) h \(min % 60) min"
    }

    /// 3.9.1: when a flight leaves on check-out day before check-out time, the check-out becomes "leave the hotel by".
    public static func checkOutBeforeFlights(_ items: [TripItem], airportBufferMin: Int = MIN_AIRPORT_MIN,
                                             travel: (TripItem, TripItem) -> Travel? = { _, _ in nil }) -> [TripItem] {
        var pairs: [String: TripItem] = [:]
        for (o, f) in checkoutFlightPairs(items) { pairs[o.id] = f }
        if pairs.isEmpty { return items }
        let airport = max(airportBufferMin, MIN_AIRPORT_MIN)
        return items.map { i in
            guard let flight = pairs[i.id] else { return i }
            let fs = flight.start!
            let t = travel(i, flight)
            let travelMin = t.map { ($0.seconds + 59) / 60 } ?? ESTIMATE_TRAVEL_MIN
            let leave = max(fs.minusMinutes(airport + travelMin), i.date.atStartOfDay())
            let how = t != nil ? "\(minutesText(travelMin)) by \(t!.mode.lowercased())" : "about \(minutesText(travelMin)) to the airport (estimate)"
            let why = "Leave the hotel by \(Fmt.clock(leave)) for your \(Fmt.clock(fs)) flight" +
                (flight.flight.isNotBlank ? " \(flight.flight)" : "") +
                ": \(how) + \(minutesText(airport)) at the airport. The hotel's check-out time is \(Fmt.clock(i.start!))."
            var c = i
            c.title = i.title.replacingFirst("Check out:", "Check out & leave:")
            c.start = leave
            c.notes = i.notes.isBlank ? why : "\(why)\n\(i.notes)"
            return c
        }
    }
}

/// Which tab a timeline item belongs on: Transportation or Activities.
public enum Categories {
    private static let TRANSPORT: Set<String> = [
        "flight", "transport", "transportation", "travel", "boat", "ferry", "train", "bus", "drive", "driving", "car", "taxi",
        "ride", "rideshare", "grab", "uber", "shuttle", "transfer", "van", "tricycle", "cruise", "metro", "subway", "rail", "jeepney",
    ]
    private static let NOT_ACTIVITY: Set<String> = ["hotel", "lodging", "stay"]
    private static let MEAL: Set<String> = ["meal", "food", "restaurant", "dinner", "lunch", "breakfast", "brunch", "cafe"]
    private static let NONLETTER = Rx("[^a-z]+")

    private static func words(_ type: String) -> [String] { NONLETTER.split(type.lowercased()).filter { !$0.isEmpty } }

    public static func isTransportType(_ type: String) -> Bool { words(type).contains { TRANSPORT.contains($0) } }
    public static func isTransport(_ i: TripItem) -> Bool {
        i.kind == .FLIGHT || (i.kind == .EVENT && words(i.type).contains { TRANSPORT.contains($0) })
    }
    public static func isActivity(_ i: TripItem) -> Bool {
        i.kind == .EVENT && !isTransport(i) && !words(i.type).contains { NOT_ACTIVITY.contains($0) }
    }
    public static func wantsPlacePhoto(_ i: TripItem) -> Bool { isActivity(i) && (i.location.isNotBlank || i.address.isNotBlank) }
    public static func placeNoun(_ type: String) -> String { words(type).contains { MEAL.contains($0) } ? "restaurant" : "place" }
}

public extension Array {
    /// Kotlin's sortedBy is stable; Swift's sort isn't guaranteed to be.
    func stableSorted(by less: (Element, Element) -> Bool) -> [Element] {
        enumerated().sorted { a, b in less(a.element, b.element) || (!less(b.element, a.element) && a.offset < b.offset) }.map { $0.element }
    }
}
