import Foundation

// Port of data/Group.kt (5.8.0): everyone on a trip, one row each in the trip sheet's "Group" tab.

public enum GroupMethod: String, Sendable, CaseIterable {
    case GOOGLE_MAPS, TRIP_SHEET
    public var label: String { self == .GOOGLE_MAPS ? "Google Maps location sharing" : "Through the trip sheet" }
    public static func parse(_ s: String) -> GroupMethod {
        let t = s.trimmed
        return t.equalsIgnoreCase(TRIP_SHEET.label) || t.equalsIgnoreCase("TRIP_SHEET") ? .TRIP_SHEET : .GOOGLE_MAPS
    }
}

public struct GroupMember: Hashable, Sendable {
    public var name: String, email: String, method: GroupMethod = .GOOGLE_MAPS, mapsLink: String = ""
    public var lat: Double? = nil, lng: Double? = nil, accuracyM: Int? = nil, battery: Int? = nil
    public var updated: Date? = nil, pingFrom: String = "", pingAt: Date? = nil, lowBatteryAt: Date? = nil, batteryAt: Date? = nil
    /// Sheet row number (2 = first member); 0 when not in the sheet yet.
    public var row: Int = 0
    public init(name: String, email: String, method: GroupMethod = .GOOGLE_MAPS, mapsLink: String = "", lat: Double? = nil, lng: Double? = nil,
                accuracyM: Int? = nil, battery: Int? = nil, updated: Date? = nil, pingFrom: String = "", pingAt: Date? = nil,
                lowBatteryAt: Date? = nil, batteryAt: Date? = nil, row: Int = 0) {
        self.name = name; self.email = email; self.method = method; self.mapsLink = mapsLink; self.lat = lat; self.lng = lng
        self.accuracyM = accuracyM; self.battery = battery; self.updated = updated; self.pingFrom = pingFrom; self.pingAt = pingAt
        self.lowBatteryAt = lowBatteryAt; self.batteryAt = batteryAt; self.row = row
    }
    public var hasSpot: Bool { lat != nil && lng != nil }
    public var key: String { email.trimmed.lowercased() }
}

public enum TripGroup {
    public static let TAB = "Group"
    public static let HEADER = ["Name", "Email", "Method", "Google Maps link", "Latitude", "Longitude", "Accuracy (m)", "Battery %",
                                "Updated", "Ping from", "Ping at", "Low battery at", "Battery at"]
    public static let COL_BATTERY = 8, COL_BATTERY_AT = 13
    public static let BATTERY_MIN_GAP_MIN = 10, BATTERY_STEP = 5, LOW_BATTERY = 5, BATTERY_REARM = 10

    /// java.time.Instant.parse / toString (UTC, "Z").
    public static func time(_ s: String) -> Date? {
        let t = s.trimmed; if t.isEmpty { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: t) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: t)
    }
    public static func str(_ d: Date?) -> String {
        guard let d else { return "" }
        let f = ISO8601DateFormatter()
        let ms = Int((d.timeIntervalSince1970 * 1000).rounded()) % 1000
        f.formatOptions = ms == 0 ? [.withInternetDateTime] : [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }
    private static func num(_ d: Double?) -> String { d.map { String(format: "%.6f", $0) } ?? "" }
    private static func dbl(_ s: String) -> Double? { s.toDoubleOrNull }

    public static func parse(_ rows: [[String]]) -> [GroupMember] {
        guard let head = rows.first else { return [] }
        let h = head.map { $0.trimmed.lowercased() }
        var c: [String: Int] = [:]; for n in HEADER { c[n] = h.firstIndex(of: n.lowercased()) ?? -1 }
        return rows.dropFirst().enumerated().compactMap { (i, r) in
            func v(_ n: String) -> String { let ix = c[n] ?? -1; return ix >= 0 ? (r.getOrNil(ix) ?? "").trimmed : "" }
            let email = v("Email")
            if email.isBlank && v("Name").isBlank { return nil }
            return GroupMember(name: v("Name").ifBlank(email.substringBefore("@")), email: email, method: .parse(v("Method")),
                               mapsLink: v("Google Maps link"), lat: dbl(v("Latitude")), lng: dbl(v("Longitude")),
                               accuracyM: dbl(v("Accuracy (m)")).map { Int($0) }, battery: dbl(v("Battery %")).map { Int($0) },
                               updated: time(v("Updated")), pingFrom: v("Ping from"), pingAt: time(v("Ping at")),
                               lowBatteryAt: time(v("Low battery at")), batteryAt: time(v("Battery at")), row: i + 2)
        }
    }

    public static func row(_ m: GroupMember) -> [String] {
        [m.name, m.email, m.method.label, m.mapsLink, num(m.lat), num(m.lng), m.accuracyM.map(String.init) ?? "",
         m.battery.map(String.init) ?? "", str(m.updated), m.pingFrom, str(m.pingAt), str(m.lowBatteryAt), str(m.batteryAt)]
    }

    public static func batteryTime(_ m: GroupMember) -> Date? { m.batteryAt ?? m.updated }
    public static func batteryText(_ m: GroupMember, now: Date = Date()) -> String? {
        guard let b = m.battery else { return nil }
        return "\(b)%" + (batteryTime(m).map { " · " + ageText($0, now: now) } ?? "")
    }
    public static func needsAnswer(_ me: GroupMember?) -> Bool {
        guard let me, let p = me.pingAt else { return false }
        return me.method == .TRIP_SHEET && (me.updated == nil || p > me.updated!)
    }
    public static func newLowBattery(_ others: [GroupMember], told: [String: Date]) -> [GroupMember] {
        others.filter { m in
            guard let lb = m.lowBatteryAt else { return false }
            guard let t = told[m.key] else { return true }
            return lb > t
        }
    }

    private static func fmt(_ pattern: String, _ d: Date, _ tz: TimeZone) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz; f.dateFormat = pattern
        f.amSymbol = "AM"; f.pmSymbol = "PM"
        return f.string(from: d)
    }
    public static func ageText(_ t: Date?, now: Date = Date(), zone: TimeZone = .current) -> String {
        guard let t else { return "no location yet" }
        let secs = max(0, now.timeIntervalSince(t)), mins = Int(secs / 60), hours = Int(secs / 3600)
        if mins < 1 { return "just now" }
        if mins < 60 { return "\(mins) min ago" }
        if hours < 24 { return "\(hours) h ago" }
        return fmt("MMM d, h:mm a", t, zone)
    }
    public static func clock(_ t: Date?, now: Date = Date(), zone: TimeZone = .current) -> String {
        guard let t else { return "unknown time" }
        let same = fmt("yyyy-MM-dd", t, zone) == fmt("yyyy-MM-dd", now, zone)
        return fmt(same ? "h:mm a" : "MMM d, h:mm a", t, zone)
    }
    public static func dest(_ m: GroupMember) -> String { m.hasSpot ? String(format: "%.6f,%.6f", m.lat!, m.lng!) : "" }

    private static let MAPS_LINK = Rx("^https://(maps\\.app\\.goo\\.gl|goo\\.gl/maps|(www\\.)?google\\.[a-z.]+/maps|maps\\.google\\.[a-z.]+)/\\S*$")
    public static func isMapsLink(_ s: String) -> Bool { MAPS_LINK.matches(s.trimmed) }
    private static let MAPS_LINK_IN_TEXT = Rx("https?://(maps\\.app\\.goo\\.gl|goo\\.gl/maps|(www\\.)?google\\.[a-z.]+/maps|maps\\.google\\.[a-z.]+)/[^\\s<>\"'()\\[\\]]*", ignoreCase: true)
    private static let HTTP = Rx("^http://", ignoreCase: true)
    public static func findMapsLink(_ text: String) -> String? {
        guard var v = MAPS_LINK_IN_TEXT.find(text)?.value else { return nil }
        while let l = v.last, ".,;:!?".contains(l) { v.removeLast() }
        if let m = HTTP.find(v) { v = "https://" + String(v[m.range.upperBound...]) }
        return isMapsLink(v) ? v : nil
    }
}
