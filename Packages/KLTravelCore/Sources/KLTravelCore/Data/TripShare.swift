import Foundation

// Port of data/TripShare.kt: one trip as a ".kltrip" file, readable by the Android app and the iPhone app alike.
public enum TripShare {
    public static let FORMAT = 1
    public static let APP = "KLTravelTrip"
    public static let EXT = "kltrip"
    public static let MIME = "application/json"

    public struct Parsed: Sendable {
        public let name: String, sheetUrl: String, events: [EventEntity], hotels: [HotelEntity], from: String, modes: [String: String]
        public var summary: String {
            var p = ["\(events.count) \(events.count == 1 ? "event" : "events")"]
            if hotels.count > 0 { p.append("\(hotels.count) \(hotels.count == 1 ? "stay" : "stays")") }
            return p.joined(separator: ", ")
        }
    }

    private static let PREFIX = Rx("^t\\d+_")
    /// The row id without this phone's trip prefix ("t3_e1a2b" -> "e1a2b").
    public static func rawId(_ id: String) -> String { PREFIX.replace(id, "") }

    private static func nul(_ v: Any?) -> Any { v ?? NSNull() }

    public static func encode(name: String, sheetUrl: String, events: [EventEntity], hotels: [HotelEntity], appVersion: String,
                              from: String = "", modes: [String: String] = [:]) -> String {
        let ev: [[String: Any]] = events.map { e in
            ["id": rawId(e.id), "date": e.date, "start": nul(e.startTime), "end": nul(e.endTime), "type": e.type, "title": e.title,
             "location": e.location, "address": e.address, "flight": e.flight, "confirmation": e.confirmation, "cost": nul(e.cost),
             "transport": e.transport, "notes": e.notes, "seat": e.seat, "aircraft": e.aircraft, "cabin": e.cabin,
             "currency": e.currency, "paid": e.paid, "status": e.status]
        }
        let ho: [[String: Any]] = hotels.map { h in
            ["id": rawId(h.id), "name": h.name, "address": h.address, "checkInDate": h.checkInDate, "checkInTime": nul(h.checkInTime),
             "checkOutDate": h.checkOutDate, "checkOutTime": nul(h.checkOutTime), "confirmation": h.confirmation, "phone": h.phone,
             "cost": nul(h.cost), "notes": h.notes, "website": h.website, "currency": h.currency, "paid": h.paid]
        }
        var md: [String: String] = [:]; for (k, v) in modes { md[rawId(k)] = v }
        let root: [String: Any] = ["app": APP, "format": FORMAT, "appVersion": appVersion, "name": name, "sheetUrl": sheetUrl,
                                   "from": from.trimmed, "modes": md, "events": ev, "hotels": ho]
        let data = try! JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        return String(data: data, encoding: .utf8)!
    }

    private static func str(_ o: [String: Any], _ k: String) -> String {
        switch o[k] { case let s as String: return s; case let n as NSNumber: return n.stringValue; default: return "" }
    }
    private static func strOrNil(_ o: [String: Any], _ k: String) -> String? { let s = str(o, k); return s.isBlank ? nil : s }
    private static func dbl(_ o: [String: Any], _ k: String) -> Double? {
        switch o[k] { case let n as NSNumber: return n.doubleValue; case let s as String: return Double(s); default: return nil }
    }
    private static func validTime(_ s: String) -> Bool { LocalTime.parse(s) != nil }
    private static let MODES: Set<String> = ["DRIVE", "RIDESHARE", "TRANSIT", "WALK"]

    /// Throws KLError with a readable message when it isn't a shared trip.
    public static func decode(_ text: String) throws -> Parsed {
        let bad = "That isn't a shared KL Travel trip."
        guard let start = text.firstIndex(of: "{"),
              let root = (try? JSONSerialization.jsonObject(with: Data(text[start...].utf8))) as? [String: Any] else { throw KLError(bad) }
        guard str(root, "app") == APP else { throw KLError(bad) }
        let fmt = (root["format"] as? NSNumber)?.intValue ?? 0
        guard (1...FORMAT).contains(fmt) else { throw KLError("This trip was shared from a newer KL Travel. Update the app first.") }
        let events = root["events"] as? [[String: Any]] ?? []
        let hotels = root["hotels"] as? [[String: Any]] ?? []
        let ev: [EventEntity] = events.compactMap { o in
            let date = str(o, "date"); guard LocalDate.parse(date) != nil else { return nil }
            let cur = str(o, "currency").uppercased()
            return EventEntity(
                id: str(o, "id").ifBlank("e" + "\(date)|\(str(o, "start"))|\(str(o, "title"))".javaHashHex),
                date: date, startTime: strOrNil(o, "start").flatMap { validTime($0) ? $0 : nil }, endTime: strOrNil(o, "end").flatMap { validTime($0) ? $0 : nil },
                type: str(o, "type"), title: str(o, "title"), location: str(o, "location"), address: str(o, "address"), flight: str(o, "flight"),
                confirmation: str(o, "confirmation"), cost: dbl(o, "cost"), transport: str(o, "transport"), notes: str(o, "notes"),
                seat: str(o, "seat"), aircraft: str(o, "aircraft"), cabin: str(o, "cabin"),
                currency: cur.count == 3 ? cur : "", paid: LocalDate.parse(str(o, "paid")) != nil ? str(o, "paid") : "",
                status: str(o, "status").equalsIgnoreCase("Skipped") ? "Skipped" : "")
        }
        let ho: [HotelEntity] = hotels.compactMap { o in
            let inD = str(o, "checkInDate"); guard LocalDate.parse(inD) != nil else { return nil }
            let outD = LocalDate.parse(str(o, "checkOutDate")) != nil ? str(o, "checkOutDate") : inD
            let cur = str(o, "currency").uppercased()
            return HotelEntity(
                id: str(o, "id").ifBlank("h" + "\(str(o, "name"))|\(inD)".javaHashHex), name: str(o, "name"), address: str(o, "address"),
                checkInDate: inD, checkInTime: strOrNil(o, "checkInTime").flatMap { validTime($0) ? $0 : nil }, checkOutDate: outD,
                checkOutTime: strOrNil(o, "checkOutTime").flatMap { validTime($0) ? $0 : nil }, confirmation: str(o, "confirmation"),
                phone: str(o, "phone"), cost: dbl(o, "cost"), notes: str(o, "notes"), website: str(o, "website"),
                currency: cur.count == 3 ? cur : "", paid: LocalDate.parse(str(o, "paid")) != nil ? str(o, "paid") : "")
        }
        guard !ev.isEmpty || !ho.isEmpty else { throw KLError("That shared trip is empty.") }
        var modes: [String: String] = [:]
        for (k, v) in (root["modes"] as? [String: Any] ?? [:]) { if let s = v as? String, MODES.contains(s) { modes[k] = s } }
        return Parsed(name: str(root, "name").trimmed.ifBlank("Shared trip"), sheetUrl: str(root, "sheetUrl").trimmed, events: ev, hotels: ho,
                      from: str(root, "from").trimmed.take(40), modes: modes)
    }

    private static let UNSAFE = Rx("[^A-Za-z0-9 _-]")
    public static func fileName(_ name: String) -> String { UNSAFE.replace(name, "").trimmed.ifBlank("Trip") + ".\(EXT)" }
}
