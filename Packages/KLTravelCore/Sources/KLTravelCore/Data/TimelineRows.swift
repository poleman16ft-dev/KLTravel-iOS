import Foundation

// Port of TimelineScreen.kt's row building and the layover card's wording (kept here so it's unit-tested).

public enum Row: Hashable, Identifiable, Sendable {
    case header(LocalDate)
    case connection(Layover)
    case entry(TripItem)

    public var id: String {
        switch self {
        case .header(let d): "h:\(d)"
        case .connection(let l): "c:\(l.from.id)>\(l.to.id)"
        case .entry(let i): "e:\(i.id)"
        }
    }
    public var kindName: String { switch self { case .header: "Header"; case .connection: "Connection"; case .entry: "Entry" } }
}

public func buildRows(_ items: [TripItem], _ layovers: [Layover] = [], collapsed: Set<LocalDate> = []) -> [Row] {
    var out: [Row] = []
    var last: LocalDate? = nil
    var byNext: [String: Layover] = [:]
    for l in layovers { byNext[l.to.id] = l }
    let ids = Set(items.map { $0.id })
    for i in items {
        if i.date != last { out.append(.header(i.date)); last = i.date }
        if collapsed.contains(i.date) { continue }
        if let l = byNext[i.id], ids.contains(l.from.id) { out.append(.connection(l)) }
        out.append(.entry(i))
    }
    return out
}

public extension Layover {
    /// Card heading: "Layover in TPE: 2h 15m", "Stopover in TPE: 22h 25m", ...
    var headText: String {
        switch level {
        case .MISSED: "Connection at \(airport) at risk"
        case .UNKNOWN: "Connection at \(airport): arrival time missing"
        case .STAY: "Stopover in \(airport): \(durationText())"
        default: "Layover in \(airport): \(durationText())"
        }
    }
    var timesText: String {
        if let a = arrives {
            return "Lands \(Fmt.clock(a)) · \(to.flight.ifBlank("next flight")) leaves \(Fmt.clock(departs))" + (live ? " · live times" : "")
        }
        return "\(to.flight.ifBlank("Next flight")) leaves \(Fmt.clock(departs))"
    }
    var noteText: String {
        switch level {
        case .MISSED: "Delays may make you miss this connection. Check with the airline."
        case .SHORT: "Short connection: head straight to the next gate."
        case .LONG: "Long layover: a lounge could make the wait easier."
        case .STAY: hotel ? "Overnight stopover with a hotel stay in between." : "Overnight stopover."
        case .UNKNOWN: "Add the arrival time for \(from.flight.ifBlank("the first flight")) (End Time, or \"arrives 5:25 AM\" in Notes) to see the layover time."
        case .OK: ""
        }
    }
}
