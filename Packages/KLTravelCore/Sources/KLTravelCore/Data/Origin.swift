import Foundation

// Port of net/OriginResolver.kt (the pure parts) and LeaveBy.

public enum Place: Hashable, Sendable {
    case address(String)
    case coord(Double, Double)
}

public struct Origin: Hashable, Sendable { public let place: Place; public let label: String
    public init(place: Place, label: String) { self.place = place; self.label = label } }

public enum OriginResolver {
    /// Previous stop (skipping flights, whose address is the departure airport), else the hotel you are checked into.
    public static func previousStop(_ target: TripItem, _ all: [TripItem]) -> Origin? {
        let before = all.filter { $0.id != target.id && $0.sortKey < target.sortKey && $0.address.isNotBlank }
        if target.isFlight, let out = before.last(where: { $0.date == target.date && $0.kind == .HOTEL_OUT }) {
            if before.last(where: { $0.date == target.date && !$0.isFlight })?.id == out.id { return Origin(place: .address(out.address), label: out.location) }
        }
        if let prev = before.last(where: { $0.date == target.date && !$0.isFlight && $0.kind != .HOTEL_OUT }) {
            return Origin(place: .address(prev.address), label: prev.location.ifBlank(prev.title))
        }
        if let hotel = before.last(where: { $0.kind == .HOTEL_IN }) {
            let checkedOut = before.contains { $0.kind == .HOTEL_OUT && $0.id.removingSuffix("_out") == hotel.id.removingSuffix("_in") }
            if !checkedOut { return Origin(place: .address(hotel.address), label: hotel.location) }
        }
        return nil
    }
}

public enum LeaveBy {
    public static func compute(_ item: TripItem, durationSec: Int, leaveBufferMin: Int, airportBufferMin: Int) -> LocalDateTime? {
        guard let start = item.start else { return nil }
        let buffer = item.isFlight ? airportBufferMin : leaveBufferMin
        // minusSeconds then minutes; whole minutes on the clock (seconds round down like java's LocalDateTime minus)
        let secMin = (durationSec + 59) / 60
        return start.minusMinutes(secMin + buffer)
    }
}
