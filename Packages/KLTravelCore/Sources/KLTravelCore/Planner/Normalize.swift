import Foundation

// Port of planner/core/Normalize.kt: turns messy user / email text into the exact formats KL Travel reads.
public enum Normalize {
    private static let MONTHS: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6,
        "jul": 7, "aug": 8, "sep": 9, "sept": 9, "oct": 10, "nov": 11, "dec": 12,
    ]
    static let MON = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
    private static let WEEKDAY = "(?:mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)[a-z]*\\.?,?\\s*"

    private static let ISO = Rx("(\\d{4})-(\\d{1,2})-(\\d{1,2})")
    private static let US_FULL = Rx("(\\d{1,2})/(\\d{1,2})/(\\d{2,4})")
    private static let US_SHORT = Rx("(\\d{1,2})/(\\d{1,2})(?!\\d|/)")
    private static let MON_FIRST = Rx("\(MON)\\.?\\s+(\\d{1,2})(?!\\d)(?:st|nd|rd|th)?(?:,?\\s+(\\d{4}))?", ignoreCase: true)
    private static let DAY_FIRST = Rx("(\\d{1,2})(?:st|nd|rd|th)?\\s+\(MON)\\.?(?:,?\\s+(\\d{4}))?", ignoreCase: true)
    private static let WEEKDAY_PREFIX = Rx("^\(WEEKDAY)", ignoreCase: true)

    static func monthNum(_ s: String) -> Int {
        let k4 = s.lowercased().take(4)
        return MONTHS[k4 == "sept" ? "sept" : k4.take(3)] ?? 0
    }

    private static func build(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? { LocalDate.of(y, m, d) }

    /// A date with no year is assumed to be the next occurrence on or after (ref - 30 days).
    private static func inferYear(_ m: Int, _ d: Int, _ ref: LocalDate) -> LocalDate? {
        guard let thisYear = build(ref.year, m, d) else { return nil }
        return thisYear.isBefore(ref.minusDays(30)) ? build(ref.year + 1, m, d) : thisYear
    }

    private static let SHEETS_SERIAL = Rx("^[1-9]\\d{4}(\\.0+)?$")

    /// Returns yyyy-MM-dd or nil when the text is not a date.
    public static func date(_ raw: String?, ref: LocalDate = LocalDate.now()) -> String? {
        guard let raw, raw.isNotBlank else { return nil }
        let s = WEEKDAY_PREFIX.replace(raw.trimmed, "")
        if SHEETS_SERIAL.matches(s), let n = Int(s.substringBefore(".")) { return LocalDate(1899, 12, 30).plusDays(n).description }
        if let m = ISO.find(s) { return build(Int(m.group(1))!, Int(m.group(2))!, Int(m.group(3))!)?.description }
        if let m = US_FULL.find(s) {
            var y = Int(m.group(3))!
            if m.group(3).count == 2 { y += 2000 }
            return build(y, Int(m.group(1))!, Int(m.group(2))!)?.description
        }
        if let m = MON_FIRST.find(s) {
            let mo = monthNum(m.group(1)), d = Int(m.group(2))!, y = m.group(3)
            return (y.isEmpty ? inferYear(mo, d, ref) : build(Int(y)!, mo, d))?.description
        }
        if let m = DAY_FIRST.find(s) {
            let d = Int(m.group(1))!, mo = monthNum(m.group(2)), y = m.group(3)
            return (y.isEmpty ? inferYear(mo, d, ref) : build(Int(y)!, mo, d))?.description
        }
        if let m = US_SHORT.find(s) { return inferYear(Int(m.group(1))!, Int(m.group(2))!, ref)?.description }
        return nil
    }

    private static let TIME_12 = Rx("(?<![\\d:.])(\\d{1,2})(?:[:.]?(\\d{2})(?::\\d{2})?)?\\s*([ap])\\.?\\s*(?:m\\.?)?(?![a-z])", ignoreCase: true)
    private static let TIME_24 = Rx("(\\d{1,2}):(\\d{2})")
    private static let TIME_MIL = Rx("^\\d{3,4}$")

    /// Returns "h:mm AM/PM" or nil.
    public static func time(_ raw: String?) -> String? {
        guard let raw, raw.isNotBlank else { return nil }
        let s = raw.trimmed
        if s.equalsIgnoreCase("noon") { return "12:00 PM" }
        if s.equalsIgnoreCase("midnight") { return "12:00 AM" }
        if let m = TIME_12.find(s) {
            let h = Int(m.group(1))!, min = Int(m.group(2).ifEmpty("00"))!
            guard (1...12).contains(h), (0...59).contains(min) else { return nil }
            return "\(h):\(String(format: "%02d", min)) \(m.group(3).uppercased())M"
        }
        if let m = TIME_24.find(s) {
            let h = Int(m.group(1))!, min = Int(m.group(2))!
            guard (0...23).contains(h), (0...59).contains(min) else { return nil }
            return military24to12(h, min)
        }
        if TIME_MIL.matches(s) {
            let h = Int(s.dropLast(2))!, min = Int(s.suffix(2))!
            guard (0...23).contains(h), (0...59).contains(min) else { return nil }
            return military24to12(h, min)
        }
        return nil
    }

    private static func military24to12(_ h: Int, _ min: Int) -> String {
        let suffix = h >= 12 ? "PM" : "AM"
        let h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h)
        return "\(h12):\(String(format: "%02d", min)) \(suffix)"
    }

    private static let COST = Rx("-?\\d[\\d,]*(?:\\.\\d+)?")
    /// Returns a plain number string ("118.09", "420") or nil.
    public static func cost(_ raw: String?) -> String? {
        guard let raw, raw.isNotBlank, let m = COST.find(raw) else { return nil }
        guard let d = Decimal(string: m.value.replacingOccurrences(of: ",", with: "")) else { return nil }
        var v = d, r = Decimal()
        NSDecimalRound(&r, &v, 2, .plain)
        var s = NSDecimalNumber(decimal: r).stringValue
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s == "-0" ? "0" : s
    }

    private static let FLIGHT = Rx("^([A-Za-z][A-Za-z0-9]|[0-9][A-Za-z])\\s*-?\\s*(\\d{1,4})$")
    public static func flightNo(_ raw: String?) -> String? {
        guard let raw, raw.isNotBlank, let m = FLIGHT.find(raw.trimmed) else { return nil }
        var n = m.group(2); while n.hasPrefix("0") { n.removeFirst() }
        return (m.group(1) + n.ifEmpty("0")).uppercased()
    }

    private static let SEAT_SPLIT = Rx("\\s*(?:/|;|,|&|\\band\\b)\\s*", ignoreCase: true)
    private static let SEAT_TOKEN = Rx("^(.*?)\\s*(\\d{1,3}[A-Za-z])$")
    /// "luis 2a, sabrina 2b" -> "luis 2A / sabrina 2B".
    public static func seat(_ raw: String?) -> String {
        guard let raw, raw.isNotBlank else { return "" }
        let tokens = SEAT_SPLIT.split(raw).map { $0.trimmed }.filter { !$0.isEmpty }
        return tokens.map { t in
            guard let m = SEAT_TOKEN.find(t) else { return t }
            return (m.group(1).trimmed + " " + m.group(2).uppercased()).trimmed
        }.joined(separator: " / ")
    }

    /// US numbers become "+1 214-741-7700"; others keep their digits.
    public static func phone(_ raw: String?) -> String {
        guard let raw, raw.isNotBlank else { return "" }
        var s = raw.trimmed.removingPrefix("tel:").trimmed
        if s.hasPrefix("'") { s.removeFirst() }
        let digits = String(s.filter { $0.isASCII && $0.isNumber })
        let hasPlus = s.hasPrefix("+")
        func sub(_ a: Int, _ b: Int) -> String { let c = Array(digits); return String(c[a..<b]) }
        if digits.count == 10 && !hasPlus { return "+1 \(sub(0, 3))-\(sub(3, 6))-\(sub(6, 10))" }
        if digits.count == 11 && digits.hasPrefix("1") { return "+1 \(sub(1, 4))-\(sub(4, 7))-\(sub(7, 11))" }
        return s
    }

    public static func canonical(_ value: String?, _ options: [String]) -> String {
        let v = value?.trimmed ?? ""
        if v.isEmpty { return "" }
        return options.first { $0.equalsIgnoreCase(v) } ?? v
    }

    private static let FIND_CANDIDATES: [Rx] = [
        Rx("\\d{4}-\\d{1,2}-\\d{1,2}"),
        Rx("\\d{1,2}/\\d{1,2}/\\d{2,4}"),
        Rx("\(MON)\\.?\\s+\\d{1,2}(?!\\d)(?:st|nd|rd|th)?,?\\s+\\d{4}", ignoreCase: true),
        Rx("\\d{1,2}(?:st|nd|rd|th)?\\s+\(MON)\\.?,?\\s+\\d{4}", ignoreCase: true),
        Rx("\(MON)\\.?\\s+\\d{1,2}(?!\\d)(?:st|nd|rd|th)?", ignoreCase: true),
    ]
    /// First date-looking thing in free text.
    public static func findDate(_ text: String, ref: LocalDate = LocalDate.now()) -> String? {
        var best: (Int, String)? = nil
        for re in FIND_CANDIDATES {
            guard let m = re.find(text), let d = date(m.value, ref: ref) else { continue }
            if best == nil || m.start < best!.0 { best = (m.start, d) }
        }
        return best?.1
    }
}
