import Foundation

// Small helpers so Kotlin code ports with the same meaning.

/// A compiled regular expression with Kotlin-like find / matches / replace. ICU syntax = Java's for what KL Travel uses.
public struct Rx: @unchecked Sendable {
    public let re: NSRegularExpression
    public init(_ pattern: String, ignoreCase: Bool = false, dotAll: Bool = false, multiline: Bool = false) {
        var o: NSRegularExpression.Options = []
        if ignoreCase { o.insert(.caseInsensitive) }
        if dotAll { o.insert(.dotMatchesLineSeparators) }
        if multiline { o.insert(.anchorsMatchLines) }
        re = try! NSRegularExpression(pattern: pattern, options: o)
    }

    public struct Match {
        public let text: String
        public let r: NSTextCheckingResult
        /// groupValues[i]: "" when the group didn't take part (like Kotlin).
        public func group(_ i: Int) -> String {
            guard i < r.numberOfRanges, let rg = Range(r.range(at: i), in: text) else { return "" }
            return String(text[rg])
        }
        public var value: String { group(0) }
        public var groupValues: [String] { (0..<r.numberOfRanges).map { group($0) } }
        /// UTF-16 offset of the match start (only used to compare which match comes first).
        public var start: Int { r.range.location }
        public var end: Int { r.range.location + r.range.length }
        public var range: Range<String.Index> { Range(r.range, in: text)! }
        public func groupRange(_ i: Int) -> Range<String.Index>? { Range(r.range(at: i), in: text) }
    }

    public func find(_ s: String, from: Int = 0) -> Match? {
        let ns = s as NSString
        guard from <= ns.length, let r = re.firstMatch(in: s, range: NSRange(location: from, length: ns.length - from)) else { return nil }
        return Match(text: s, r: r)
    }
    public func findAll(_ s: String) -> [Match] {
        re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map { Match(text: s, r: $0) }
    }
    public func containsMatch(in s: String) -> Bool { find(s) != nil }
    /// The whole string must match (Kotlin matches / matchEntire).
    public func matchEntire(_ s: String) -> Match? {
        guard let m = find(s), m.r.range.location == 0, m.r.range.length == (s as NSString).length else {
            // the first match may be shorter than a whole-string match: try anchored
            let a = Rx.anchored(re)
            guard let r = a.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
            return Match(text: s, r: r)
        }
        return m
    }
    public func matches(_ s: String) -> Bool { matchEntire(s) != nil }
    /// Replace every match; "$1" refers to groups like Java.
    public func replace(_ s: String, _ template: String) -> String {
        re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: template)
    }
    public func replace(_ s: String, transform: (Match) -> String) -> String {
        var out = "", last = s.startIndex
        for m in findAll(s) { out += s[last..<m.range.lowerBound]; out += transform(m); last = m.range.upperBound }
        return out + s[last...]
    }
    public func split(_ s: String) -> [String] {
        var out: [String] = [], last = s.startIndex
        for m in findAll(s) { out.append(String(s[last..<m.range.lowerBound])); last = m.range.upperBound }
        out.append(String(s[last...]))
        return out
    }
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var anchoredCache: [String: NSRegularExpression] = [:]
    private static func anchored(_ re: NSRegularExpression) -> NSRegularExpression {
        let key = "\(re.options.rawValue)|\(re.pattern)"
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let c = anchoredCache[key] { return c }
        let a = try! NSRegularExpression(pattern: "^(?:\(re.pattern))$", options: re.options.subtracting(.anchorsMatchLines))
        anchoredCache[key] = a
        return a
    }
}

public extension String {
    /// java.lang.String.hashCode() (UTF-16), so ids made from sheet rows match the Android app exactly.
    var javaHashCode: Int32 {
        var h: Int32 = 0
        for u in utf16 { h = h &* 31 &+ Int32(u) }
        return h
    }
    /// Integer.toHexString(hashCode()) -- two's-complement hex, no padding.
    var javaHashHex: String { String(UInt32(bitPattern: javaHashCode), radix: 16) }

    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var isNotBlank: Bool { !isBlank }
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func ifBlank(_ other: @autoclosure () -> String) -> String { isBlank ? other() : self }
    func ifEmpty(_ other: @autoclosure () -> String) -> String { isEmpty ? other() : self }
    func equalsIgnoreCase(_ o: String) -> Bool { caseInsensitiveCompare(o) == .orderedSame }
    func containsIgnoreCase(_ o: String) -> Bool { range(of: o, options: .caseInsensitive) != nil }
    func startsWithIgnoreCase(_ o: String) -> Bool { lowercased().hasPrefix(o.lowercased()) }
    func substringBefore(_ c: String) -> String { range(of: c).map { String(self[..<$0.lowerBound]) } ?? self }
    func substringAfter(_ c: String) -> String { range(of: c).map { String(self[$0.upperBound...]) } ?? self }
    func substringAfterLast(_ c: String) -> String { range(of: c, options: .backwards).map { String(self[$0.upperBound...]) } ?? self }
    func substringBeforeLast(_ c: String) -> String { range(of: c, options: .backwards).map { String(self[..<$0.lowerBound]) } ?? self }
    func removingPrefix(_ p: String) -> String { hasPrefix(p) ? String(dropFirst(p.count)) : self }
    func removingSuffix(_ p: String) -> String { hasSuffix(p) ? String(dropLast(p.count)) : self }
    func take(_ n: Int) -> String { String(prefix(max(0, n))) }
    func takeLast(_ n: Int) -> String { String(suffix(max(0, n))) }
    func replacingFirst(_ a: String, _ b: String) -> String { range(of: a).map { replacingCharacters(in: $0, with: b) } ?? self }
    /// Kotlin's Double parsing: plain numbers only.
    var toDoubleOrNull: Double? { let t = trimmed; return t.isEmpty ? nil : Double(t) }
    var toIntOrNull: Int? { Int(trimmed) }
    var lines: [String] { components(separatedBy: CharacterSet.newlines) }
}

public extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
    var isNullOrBlank: Bool { self?.isBlank ?? true }
}

public extension Array {
    func getOrNil(_ i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}

public extension Double {
    /// "%.2f"-style formatting, always with a dot.
    func fixed(_ digits: Int) -> String { String(format: "%.\(digits)f", self) }
}

/// Error thrown where the Kotlin code calls error("...").
public struct KLError: Error, CustomStringConvertible, LocalizedError, Equatable {
    public let message: String
    public init(_ m: String) { message = m }
    public var description: String { message }
    public var errorDescription: String? { message }
}

public extension String {
    /// UTF-16 based substring (Kotlin/Java String indexes), clamped to the string.
    func utf16Sub(_ from: Int, _ to: Int? = nil) -> String {
        let ns = self as NSString
        let a = max(0, min(from, ns.length)), b = max(a, min(to ?? ns.length, ns.length))
        return ns.substring(with: NSRange(location: a, length: b - a))
    }
    var utf16Length: Int { (self as NSString).length }
    /// Kotlin substringAfter(delimiter, missingDelimiterValue).
    func substringAfter(_ c: String, missing: String) -> String { range(of: c).map { String(self[$0.upperBound...]) } ?? missing }
    func substringAfterLast(_ c: String, missing: String) -> String { range(of: c, options: .backwards).map { String(self[$0.upperBound...]) } ?? missing }
    func substringBefore(_ c: String, missing: String) -> String { range(of: c).map { String(self[..<$0.lowerBound]) } ?? missing }
    /// Kotlin replaceFirstChar { it.uppercase() }.
    var capitalizedFirst: String { isEmpty ? self : prefix(1).uppercased() + dropFirst() }
}

/// Kotlin's re.find(text)?.groupValues?.getOrNull(1)?.trim()?.takeIf { it.isNotEmpty() }.
public func firstGroup(_ s: String, _ re: Rx) -> String? {
    guard let m = re.find(s) else { return nil }
    let v = m.group(1).trimmed
    return v.isEmpty ? nil : v
}
