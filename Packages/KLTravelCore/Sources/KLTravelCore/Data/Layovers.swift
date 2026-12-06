import Foundation

// Port of data/Layovers.kt.

public enum LayoverLevel: String, Sendable { case OK, SHORT, LONG, STAY, MISSED, UNKNOWN }

/// A connection between two flights that meet at the same airport. Times are local to that airport.
public struct Layover: Hashable, Sendable {
    public let from: TripItem
    public let to: TripItem
    public let airport: String
    public let arrives: LocalDateTime?
    public let departs: LocalDateTime
    /// True when live flight status changed the arrival or departure time.
    public var live: Bool = false
    /// A hotel check-in sits between the two flights.
    public var hotel: Bool = false

    public var minutes: Int? { arrives.map { LocalDateTime.minutesBetween($0, departs) } }
    public var level: LayoverLevel {
        guard let m = minutes else { return .UNKNOWN }
        if m <= 0 { return .MISSED }
        if m < Layovers.SHORT_MIN { return .SHORT }
        if hotel || m >= Layovers.STAY_MIN { return .STAY }
        if m > Layovers.LONG_MIN { return .LONG }
        return .OK
    }
    public func durationText() -> String { minutes.map { Layovers.durationText($0) } ?? "?" }
}

public enum Layovers {
    public static let SHORT_MIN = 60
    public static let LONG_MIN = 6 * 60
    public static let STAY_MIN = 12 * 60
    public static let MAX_GAP_MIN = 24 * 60

    private static let ROUTE = Rx("\\b([A-Z]{3})\\s*(?:→|➔|➝|⇒|»|->|–|—|>|-|to)\\s*([A-Z]{3})\\b")
    private static let LOC_CODE = Rx("\\(([A-Z]{3})\\)")
    private static let ARR_LIVE = Rx("Arrives (\\d{1,2}:\\d{2})")
    private static let DEP_LIVE = Rx("Now departs (\\d{1,2}:\\d{2})")

    public static func route(_ title: String) -> (String, String)? { ROUTE.find(title).map { ($0.group(1), $0.group(2)) } }
    public static func departureAirport(_ i: TripItem) -> String? { route(i.title)?.0 ?? LOC_CODE.find(i.location)?.group(1) }
    public static func arrivalAirport(_ i: TripItem) -> String? { route(i.title)?.1 }

    public static func durationText(_ min: Int) -> String {
        if min <= 0 { return "0m" }
        if min < 60 { return "\(min)m" }
        if min % 60 == 0 { return "\(min / 60)h" }
        return "\(min / 60)h \(min % 60)m"
    }

    private static func clock(_ s: String) -> LocalTime? {
        let p = s.split(separator: ":"); guard p.count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
        return LocalTime.of(h, m)
    }

    /// The date (day before, same day or day after [near]) at which the clock reads [hhmm] that is closest to [near].
    static func nearest(_ near: LocalDateTime, _ hhmm: String) -> LocalDateTime {
        guard let t = clock(hhmm) else { return near }
        return (-1...1).map { near.toLocalDate().plusDays($0).atTime(t) }
            .min { abs(LocalDateTime.minutesBetween(near, $0)) < abs(LocalDateTime.minutesBetween(near, $1)) } ?? near
    }

    private static let ARRIVE_NOTE = Rx(
        "arrive[sd]?\\b[^;]*?(\\d{1,2}:\\d{2})\\s*([AaPp][Mm])?(?:\\s+on\\s+([A-Za-z]{3})[a-z]*\\.?\\s+(\\d{1,2}))?", ignoreCase: true)

    /// Arrival written in Notes, like "arrives Taipei 5:25 AM on Feb 23". Date is nil when not given.
    public static func arrivalFromNotes(_ notes: String, _ flightDate: LocalDate) -> (LocalTime, LocalDate?)? {
        guard let m = ARRIVE_NOTE.find(notes) else { return nil }
        let p = m.group(1).split(separator: ":")
        guard p.count == 2, var h = Int(p[0]), let mi = Int(p[1]) else { return nil }
        let ap = m.group(2).uppercased()
        if !ap.isEmpty {
            guard (1...12).contains(h) else { return nil }
            if ap == "AM" { h = h == 12 ? 0 : h } else { h = h == 12 ? 12 : h + 12 }
        }
        guard let t = LocalTime.of(h, mi) else { return nil }
        var date: LocalDate? = nil
        if let mon = Fmt.monthIndex(short: m.group(3)), m.group(3).count == 3, let day = Int(m.group(4)) {
            if var d = LocalDate.of(flightDate.year, mon, day) {
                if d.isBefore(flightDate.minusDays(1)) { d = d.plusYears(1) }
                date = d
            }
        }
        return (t, date)
    }

    /// Layovers between consecutive flights. [cached] returns the saved live-status text for a flight id.
    public static func find(_ items: [TripItem], cached: (String) -> String? = { _ in nil }) -> [Layover] {
        let flights = items.filter { $0.isFlight && $0.start != nil }.stableSorted { $0.sortKey < $1.sortKey }
        var out: [Layover] = []
        guard flights.count >= 2 else { return out }
        for k in 0..<(flights.count - 1) {
            let a = flights[k], b = flights[k + 1]
            guard let hub = arrivalAirport(a), hub == departureAirport(b), let bDep = b.start, let aStart = a.start else { continue }
            let note = a.end == nil ? arrivalFromNotes(a.notes, a.date) : nil
            guard let arrClock = a.end?.toLocalTime() ?? note?.0 else {
                if (0...2).contains(LocalDate.daysBetween(a.date, b.date)) { out.append(Layover(from: a, to: b, airport: hub, arrives: nil, departs: bDep)) }
                continue
            }
            var base: LocalDateTime? = nil
            if let nd = note?.1 {
                let cand = nd.atTime(arrClock)
                if (0...MAX_GAP_MIN).contains(LocalDateTime.minutesBetween(cand, bDep)) { base = cand }
            }
            if base == nil {
                let range = arrClock >= aStart.toLocalTime() ? 0...0 : 0...2
                base = range.map { a.date.plusDays($0).atTime(arrClock) }
                    .filter { (-14 * 60...34 * 60).contains(LocalDateTime.minutesBetween(aStart, $0)) }
                    .filter { (0...MAX_GAP_MIN).contains(LocalDateTime.minutesBetween($0, bDep)) }
                    .max()
            }
            guard let b0 = base else { continue }
            var arr = b0, dep = bDep, live = false
            if let c = cached(a.id), let m = ARR_LIVE.find(c) { let n = nearest(b0, m.group(1)); if n != arr { arr = n; live = true } }
            if let c = cached(b.id), let m = DEP_LIVE.find(c) { let n = nearest(bDep, m.group(1)); if n != dep { dep = n; live = true } }
            let hotel = items.contains { h in
                h.kind == .HOTEL_IN && ((h.start.map { $0 > arr && $0 < dep } ?? false) ||
                    (!h.date.isBefore(arr.toLocalDate()) && h.date.isBefore(dep.toLocalDate())))
            }
            out.append(Layover(from: a, to: b, airport: hub, arrives: arr, departs: dep, live: live, hotel: hotel))
        }
        return out
    }
}
