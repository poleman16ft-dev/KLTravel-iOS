import Foundation

// Port of planner/core/Money.kt (5.11.0+): currency codes, symbols and formatting.
public enum Money {
    public static let COMMON = ["USD", "JPY", "PHP", "TWD", "EUR", "GBP", "CAD", "MXN", "KRW", "CNY", "HKD", "THB", "AUD", "SGD"]

    private static let SYMBOLS: [(String, String)] = [
        ("US$", "USD"), ("C$", "CAD"), ("A$", "AUD"), ("S$", "SGD"), ("HK$", "HKD"), ("NT$", "TWD"), ("MX$", "MXN"),
        ("¥", "JPY"), ("円", "JPY"), ("₱", "PHP"), ("€", "EUR"), ("£", "GBP"), ("₩", "KRW"), ("฿", "THB"), ("$", "USD"),
    ]
    private static let SYMBOL_MAP: [String: String] = Dictionary(SYMBOLS, uniquingKeysWith: { a, _ in a })
    private static let WORDS: [String: String] = ["YEN": "JPY", "PESO": "PHP", "PESOS": "PHP", "DOLLAR": "USD", "DOLLARS": "USD",
                                                  "EURO": "EUR", "EUROS": "EUR", "WON": "KRW", "BAHT": "THB"]

    /// ISO 4217 codes Java's Currency.getInstance accepts.
    static let ISO: Set<String> = Set(Locale.commonISOCurrencyCodes).union(Locale.isoCurrencyCodes)
        .union(["USD", "JPY", "PHP", "TWD", "EUR", "GBP", "CAD", "MXN", "KRW", "CNY", "HKD", "THB", "AUD", "SGD", "VND", "IDR", "MYR", "INR", "NZD", "CHF"])
        .subtracting(["XXX", "XTS"])

    /// Currencies with no minor unit (Currency.defaultFractionDigits == 0 in Java).
    static let ZERO_DECIMAL: Set<String> = ["JPY", "KRW", "VND", "CLP", "ISK", "UGX", "PYG", "XAF", "XOF", "XPF", "BIF", "DJF", "GNF",
                                             "KMF", "RWF", "VUV", "UYI"]
    static let THREE_DECIMAL: Set<String> = ["BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND"]
    /// Common currencies first, then every other ISO code A to Z (for pickers).
    public static var ISO_SORTED: [String] { COMMON + ISO.filter { !COMMON.contains($0) }.sorted() }
    public static func fractionDigits(_ code: String) -> Int { ZERO_DECIMAL.contains(code) ? 0 : (THREE_DECIMAL.contains(code) ? 3 : 2) }

    public static func isCode(_ c: String) -> Bool { c.count == 3 && c.allSatisfy { $0 >= "A" && $0 <= "Z" } && ISO.contains(c) }

    /// "jpy", "¥", "yen" -> "JPY"; blank stays blank; anything unknown is kept (upper-cased).
    public static func code(_ raw: String?) -> String {
        let s = raw?.trimmed ?? ""
        if s.isEmpty { return "" }
        let up = s.uppercased()
        if isCode(up) { return up }
        if let c = SYMBOL_MAP[s] { return c }
        if let c = WORDS[up] { return c }
        return up
    }

    private static let THREE = Rx("\\b([A-Z]{3})\\b")
    private static let WORD_RX = Rx("\\b(yen|pesos?|euros?|won|baht)\\b", ignoreCase: true)
    /// The currency a cost cell or an email's price mentions ("20,000 JPY", "¥25000", "PHP 3,400"), or "".
    public static func detect(_ text: String?) -> String {
        let t = text ?? ""
        if let c = THREE.findAll(t.uppercased()).map({ $0.group(1) }).first(where: { isCode($0) && $0 != "THE" }) { return c }
        if let k = SYMBOLS.map({ $0.0 }).sorted(by: { $0.count > $1.count }).first(where: { t.contains($0) }) { return SYMBOL_MAP[k]! }
        if let m = WORD_RX.find(t) { return WORDS[m.value.uppercased()]! }
        return ""
    }

    private static let ISO_DAY = Rx("^\\d{4}-\\d{2}-\\d{2}$")
    public static func problems(_ currency: String, _ paid: String) -> [String] {
        var out: [String] = []
        if currency.isNotBlank && !isCode(currency) { out.append("Currency \"\(currency)\" isn't a currency code (like USD, JPY, PHP)") }
        if paid.isNotBlank && !ISO_DAY.matches(paid) { out.append("Paid date not recognized: \"\(paid)\"") }
        return out
    }

    static let NICE: [String: String] = ["JPY": "¥", "PHP": "₱", "EUR": "€", "GBP": "£", "KRW": "₩", "THB": "฿", "CNY": "CN¥",
                                         "TWD": "NT$", "CAD": "CA$", "AUD": "A$", "MXN": "MX$", "HKD": "HK$", "SGD": "S$", "USD": "$"]

    /// 1234567.891 -> "1,234,567.89" (US grouping, half-even like java.text).
    public static func grouped(_ amount: Double, _ digits: Int) -> String {
        let neg = amount < 0
        var v = Decimal(abs(amount)), r = Decimal()
        NSDecimalRound(&r, &v, digits, .bankers)
        let s = NSDecimalNumber(decimal: r).stringValue
        var intPart = s.substringBefore("."), frac = s.contains(".") ? s.substringAfter(".") : ""
        while frac.count < digits { frac += "0" }
        var g = ""
        for (i, c) in intPart.reversed().enumerated() { if i > 0 && i % 3 == 0 { g.append(",") }; g.append(c) }
        intPart = String(g.reversed())
        return (neg && (Double(s) ?? 0) != 0 ? "-" : "") + intPart + (digits > 0 ? "." + frac : "")
    }

    /// "¥25,000", "$166.12", "₱3,400.00" -- the currency's own symbol and decimals.
    public static func format(_ amount: Double, _ currencyCode: String) -> String {
        let code = currencyCode.ifBlank("USD")
        guard isCode(code) else { return "\(grouped(amount, 2)) \(code)" }
        let n = grouped(amount, fractionDigits(code))
        if let sym = NICE[code] {
            return n.hasPrefix("-") ? "-\(sym)\(n.dropFirst())" : "\(sym)\(n)"
        }
        return "\(n) \(code)"
    }

    /// A Sheets number format for a cost in [code].
    public static func sheetPattern(_ code: String) -> String {
        let sym = NICE[code] ?? "\(code) "
        let decimals = isCode(code) ? fractionDigits(code) : 2
        return "\"\(sym)\"#,##0" + (decimals > 0 ? "." + String(repeating: "0", count: decimals) : "")
    }

    private static let AMOUNT = "((?:US\\$|C\\$|A\\$|S\\$|HK\\$|NT\\$|MX\\$|[¥円₱€£₩฿$]|(?:USD|JPY|PHP|TWD|EUR|GBP|CAD|MXN|KRW|CNY|HKD|THB|AUD|SGD)\\s)\\s?[\\d,]+(?:\\.\\d{1,2})?|[\\d,]+(?:\\.\\d{1,2})?\\s?(?:[A-Z]{3}\\b|円|yen\\b|pesos?\\b))"
    private static let TOTAL_LABELLED: [Rx] = [
        Rx("(?:grand total|total amount|total price|total due|amount due|amount paid|total paid|total charged|total|合計(?:金額)?|お支払(?:い)?金額|料金合計)\\s*(?:\\([^)]*\\))?\\s*[:：]?\\s*\(AMOUNT)", ignoreCase: true),
        Rx("\(AMOUNT)\\s*(?:in\\s+)?total\\b", ignoreCase: true),
    ]
    private static let AMOUNT_RX = Rx(AMOUNT, ignoreCase: true)
    private static let NON_NUM = Rx("[^\\d.]")

    /// 5.11.2: the booking's total from an email -- (plain number, currency code), or nil.
    public static func findTotal(_ text: String) -> (String, String)? {
        var hit: String? = TOTAL_LABELLED.lazy.compactMap { $0.find(text)?.group(1) }.first
        if hit == nil {
            var seen: [String] = []
            for m in AMOUNT_RX.findAll(text) { let v = m.group(1).trimmed; if !detect(v).isEmpty && !seen.contains(v) { seen.append(v) } }
            if seen.count == 1 { hit = seen[0] }
        }
        guard let h = hit else { return nil }
        var num = NON_NUM.replace(h, "")
        while num.hasSuffix(".") { num.removeLast() }
        let cur = detect(h)
        if num.isEmpty || cur.isEmpty || (Double(num) ?? 0) <= 0 { return nil }
        return (num.removingSuffix(".00"), cur)
    }

    /// What a cost shows: "¥25,000 (≈ $166.12)" when it's in another currency and a rate is known.
    public static func display(_ amount: Double, _ currency: String, _ show: String, _ rate: Double?) -> String {
        let c = currency.ifBlank(show)
        guard c != show, let rate else { return format(amount, c) }
        return "\(format(amount, c)) (≈ \(format(amount * rate, show)))"
    }
}
