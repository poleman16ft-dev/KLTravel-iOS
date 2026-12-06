import Foundation

// java.time-style calendar values (no time zones), so the Android logic ports line for line and
// behaves the same on every platform. A trip's times are local to wherever each event happens.

public struct LocalDate: Hashable, Comparable, Codable, CustomStringConvertible, Sendable {
    public let year: Int, month: Int, day: Int

    /// Days since 1970-01-01 (proleptic Gregorian), like java.time's epochDay.
    public var epochDay: Int {
        var y = year, m = month
        if m <= 2 { y -= 1; m += 9 } else { m -= 3 }
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * m + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    public init(ofEpochDay z0: Int) {
        let z = z0 + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        self.year = m <= 2 ? y + 1 : y; self.month = m; self.day = d
    }

    /// Like LocalDate.of: nil when the day doesn't exist (Feb 30).
    public static func of(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? {
        guard (1...12).contains(m), d >= 1, d <= daysIn(month: m, year: y) else { return nil }
        return LocalDate(unchecked: y, m, d)
    }
    public init(_ y: Int, _ m: Int, _ d: Int) { precondition(LocalDate.of(y, m, d) != nil, "bad date \(y)-\(m)-\(d)"); year = y; month = m; day = d }
    private init(unchecked y: Int, _ m: Int, _ d: Int) { year = y; month = m; day = d }

    public static func isLeap(_ y: Int) -> Bool { (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }
    public static func daysIn(month m: Int, year y: Int) -> Int {
        switch m { case 2: return isLeap(y) ? 29 : 28; case 4, 6, 9, 11: return 30; default: return 31 }
    }

    public static func parse(_ s: String) -> LocalDate? {
        let p = s.split(separator: "-")
        guard p.count == 3, p[0].count == 4, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]) else { return nil }
        return of(y, m, d)
    }
    public static func now() -> LocalDate { LocalDateTime.now().date }

    public func plusDays(_ n: Int) -> LocalDate { LocalDate(ofEpochDay: epochDay + n) }
    public func minusDays(_ n: Int) -> LocalDate { plusDays(-n) }
    public func plusMonths(_ n: Int) -> LocalDate {
        let total = year * 12 + (month - 1) + n
        let y = Int((Double(total) / 12).rounded(.down)), m = total - y * 12 + 1
        return LocalDate(unchecked: y, m, min(day, LocalDate.daysIn(month: m, year: y)))
    }
    public func plusYears(_ n: Int) -> LocalDate { plusMonths(12 * n) }
    public func isBefore(_ o: LocalDate) -> Bool { self < o }
    public func isAfter(_ o: LocalDate) -> Bool { self > o }
    public func atTime(_ h: Int, _ m: Int) -> LocalDateTime { LocalDateTime(self, LocalTime(h, m)) }
    public func atTime(_ t: LocalTime) -> LocalDateTime { LocalDateTime(self, t) }
    public func atStartOfDay() -> LocalDateTime { atTime(0, 0) }
    /// 1 = Monday ... 7 = Sunday (ISO, like DayOfWeek.getValue()).
    public var dayOfWeek: Int { ((epochDay % 7) + 7 + 3) % 7 + 1 }
    public static func daysBetween(_ a: LocalDate, _ b: LocalDate) -> Int { b.epochDay - a.epochDay }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }
    public static func < (a: LocalDate, b: LocalDate) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let d = LocalDate.parse(s) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date \(s)")) }
        self = d
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(description) }
}

public struct LocalTime: Hashable, Comparable, Codable, CustomStringConvertible, Sendable {
    public let hour: Int, minute: Int
    public init(_ h: Int, _ m: Int) { hour = h; minute = m }
    public static func of(_ h: Int, _ m: Int) -> LocalTime? { (0...23).contains(h) && (0...59).contains(m) ? LocalTime(h, m) : nil }
    public static let MIN = LocalTime(0, 0)
    public var minuteOfDay: Int { hour * 60 + minute }
    /// "HH:mm", the ISO form the database and sheet writer use (LocalTime.toString()).
    public var description: String { String(format: "%02d:%02d", hour, minute) }
    public static func parse(_ s: String) -> LocalTime? {
        let p = s.split(separator: ":")
        guard p.count >= 2, let h = Int(p[0]), let m = Int(p[1]) else { return nil }
        return of(h, m)
    }
    /// "9:05 AM".
    public var clock12: String { "\(hour % 12 == 0 ? 12 : hour % 12):\(String(format: "%02d", minute)) \(hour < 12 ? "AM" : "PM")" }
    public static func < (a: LocalTime, b: LocalTime) -> Bool { a.minuteOfDay < b.minuteOfDay }
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let t = LocalTime.parse(s) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad time \(s)")) }
        self = t
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(description) }
}

public struct LocalDateTime: Hashable, Comparable, Codable, CustomStringConvertible, Sendable {
    public let date: LocalDate, time: LocalTime
    public init(_ d: LocalDate, _ t: LocalTime) { date = d; time = t }
    public static func of(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> LocalDateTime { LocalDateTime(LocalDate(y, mo, d), LocalTime(h, mi)) }

    /// Minutes since 1970-01-01T00:00 (no zone).
    public var epochMinute: Int { date.epochDay * 1440 + time.minuteOfDay }
    public init(epochMinute m: Int) {
        let d = Int((Double(m) / 1440).rounded(.down))
        let r = m - d * 1440
        self.init(LocalDate(ofEpochDay: d), LocalTime(r / 60, r % 60))
    }
    public func plusMinutes(_ n: Int) -> LocalDateTime { LocalDateTime(epochMinute: epochMinute + n) }
    public func minusMinutes(_ n: Int) -> LocalDateTime { plusMinutes(-n) }
    public func plusHours(_ n: Int) -> LocalDateTime { plusMinutes(60 * n) }
    public func plusDays(_ n: Int) -> LocalDateTime { LocalDateTime(date.plusDays(n), time) }
    public func withMinute(_ m: Int) -> LocalDateTime { LocalDateTime(date, LocalTime(time.hour, m)) }
    public func toLocalDate() -> LocalDate { date }
    public func toLocalTime() -> LocalTime { time }
    public func isBefore(_ o: LocalDateTime) -> Bool { self < o }
    public func isAfter(_ o: LocalDateTime) -> Bool { self > o }
    /// Whole minutes from a to b (Duration.between(a, b).toMinutes()).
    public static func minutesBetween(_ a: LocalDateTime, _ b: LocalDateTime) -> Int { b.epochMinute - a.epochMinute }

    /// The phone's wall clock now, in its own time zone.
    public static func now(_ tz: TimeZone = .current) -> LocalDateTime { from(Date(), tz) }
    public static func from(_ d: Date, _ tz: TimeZone = .current) -> LocalDateTime {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return LocalDateTime(LocalDate(c.year!, c.month!, c.day!), LocalTime(c.hour!, c.minute!))
    }
    /// This wall-clock time as an instant in [tz].
    public func toDate(_ tz: TimeZone = .current) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        return cal.date(from: DateComponents(year: date.year, month: date.month, day: date.day, hour: time.hour, minute: time.minute)) ?? Date()
    }

    /// "2026-11-26T09:30".
    public var description: String { "\(date)T\(time)" }
    public static func parse(_ s: String) -> LocalDateTime? {
        let p = s.split(separator: "T")
        guard p.count == 2, let d = LocalDate.parse(String(p[0])), let t = LocalTime.parse(String(p[1])) else { return nil }
        return LocalDateTime(d, t)
    }
    public static func < (a: LocalDateTime, b: LocalDateTime) -> Bool { a.epochMinute < b.epochMinute }
    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let v = LocalDateTime.parse(s) else { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad date-time \(s)")) }
        self = v
    }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(description) }
}

/// Text formats used across the app (US English, like Android's Locale.US formatters).
public enum Fmt {
    static let monthsShort = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let monthsLong = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    static let daysShort = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let daysLong = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// "h:mm a" -> "9:05 AM".
    public static func clock(_ t: LocalTime) -> String { t.clock12 }
    public static func clock(_ t: LocalDateTime) -> String { t.time.clock12 }
    /// "EEEE, MMMM d, yyyy" -> "Sunday, February 21, 2027".
    public static func dayHeading(_ d: LocalDate) -> String { "\(daysLong[d.dayOfWeek - 1]), \(monthsLong[d.month - 1]) \(d.day), \(d.year)" }
    /// "MMM d" -> "Feb 21".
    public static func monthDay(_ d: LocalDate) -> String { "\(monthsShort[d.month - 1]) \(d.day)" }
    /// "EEE, MMM d" -> "Sun, Feb 21".
    public static func shortDay(_ d: LocalDate) -> String { "\(daysShort[d.dayOfWeek - 1]), \(monthsShort[d.month - 1]) \(d.day)" }
    /// "MMM d, yyyy" -> "Feb 21, 2027".
    public static func medium(_ d: LocalDate) -> String { "\(monthsShort[d.month - 1]) \(d.day), \(d.year)" }
    public static func monthIndex(short s: String) -> Int? {
        let k = s.lowercased().prefix(3)
        return monthsShort.firstIndex { $0.lowercased() == k }.map { $0 + 1 }
    }
}
