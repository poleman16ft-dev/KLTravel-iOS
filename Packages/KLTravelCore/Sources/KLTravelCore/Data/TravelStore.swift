import Foundation

/// Replaces Android's Room database (data/Db.kt): one JSON file per trip for events and lodging, one for expenses.
/// Same queries and the same ordering as the DAO.
public final class TravelStore: @unchecked Sendable {
    let dir: URL
    private let lock = NSLock()
    private var cache: [String: Any] = [:]
    /// Called after any write (the app refreshes its screens and widget).
    public var onChange: (() -> Void)?

    public init(dir: URL) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    struct TripData: Codable { var events: [EventEntity] = []; var hotels: [HotelEntity] = [] }

    private func tripURL(_ id: Int64) -> URL { dir.appendingPathComponent("trip_\(id).json") }
    private var expensesURL: URL { dir.appendingPathComponent("expenses.json") }

    private func load<T: Codable>(_ url: URL, _ def: T) -> T {
        if let c = cache[url.path] as? T { return c }
        let v = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? def
        cache[url.path] = v
        return v
    }
    private func save<T: Codable>(_ url: URL, _ v: T) {
        cache[url.path] = v
        if let d = try? JSONEncoder().encode(v) { try? d.write(to: url, options: .atomic) }
    }

    private func withLock<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    // ORDER BY date, startTime (NULL first, as SQLite sorts it)
    static func eventOrder(_ a: EventEntity, _ b: EventEntity) -> Bool {
        if a.date != b.date { return a.date < b.date }
        switch (a.startTime, b.startTime) {
        case (nil, nil): return false
        case (nil, _): return true
        case (_, nil): return false
        case (let x?, let y?): return x < y
        }
    }

    public func events(_ tripId: Int64) -> [EventEntity] {
        withLock { load(tripURL(tripId), TripData()).events.stableSorted(by: Self.eventOrder) }
    }
    public func hotels(_ tripId: Int64) -> [HotelEntity] {
        withLock { load(tripURL(tripId), TripData()).hotels.stableSorted { $0.checkInDate < $1.checkInDate } }
    }
    public func replaceAll(_ tripId: Int64, events: [EventEntity], hotels: [HotelEntity]) {
        withLock {
            // INSERT OR REPLACE by id: last one wins, order of first appearance kept.
            var seenE: [String: Int] = [:], ev: [EventEntity] = []
            for e in events { if let i = seenE[e.id] { ev[i] = e } else { seenE[e.id] = ev.count; ev.append(e) } }
            var seenH: [String: Int] = [:], ho: [HotelEntity] = []
            for h in hotels { if let i = seenH[h.id] { ho[i] = h } else { seenH[h.id] = ho.count; ho.append(h) } }
            save(tripURL(tripId), TripData(events: ev, hotels: ho))
        }
        onChange?()
    }
    public func deleteTrip(_ tripId: Int64) {
        withLock {
            cache[tripURL(tripId).path] = nil
            try? FileManager.default.removeItem(at: tripURL(tripId))
            let all: [ExpenseEntity] = load(expensesURL, [])
            save(expensesURL, all.filter { $0.tripId != tripId })
        }
        onChange?()
    }
    public func span(_ tripId: Int64) -> TripSpan {
        let e = events(tripId).map { $0.date }
        return TripSpan(firstDate: e.min(), lastDate: e.max(), n: e.count)
    }

    // ORDER BY date DESC, id DESC
    public func expenses(_ tripId: Int64) -> [ExpenseEntity] {
        withLock { (load(expensesURL, []) as [ExpenseEntity]).filter { $0.tripId == tripId }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id > $1.id } }
    }
    @discardableResult public func addExpense(_ e: ExpenseEntity) -> ExpenseEntity {
        let saved: ExpenseEntity = withLock {
            var all: [ExpenseEntity] = load(expensesURL, [])
            var x = e; x.id = (all.map { $0.id }.max() ?? 0) + 1
            all.append(x); save(expensesURL, all); return x
        }
        onChange?(); return saved
    }
    public func deleteExpense(_ id: Int64) {
        withLock { let all: [ExpenseEntity] = load(expensesURL, []); save(expensesURL, all.filter { $0.id != id }) }
        onChange?()
    }
    public func allExpenses() -> [ExpenseEntity] { withLock { (load(expensesURL, []) as [ExpenseEntity]).sorted { $0.id < $1.id } } }
    public func replaceExpenses(_ l: [ExpenseEntity]) {
        withLock { save(expensesURL, l.enumerated().map { var x = $0.element; x.id = Int64($0.offset + 1); return x }) }
        onChange?()
    }
}
