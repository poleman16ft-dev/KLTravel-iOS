import Foundation

// Port of data/ReceiptParser.kt (5.13.2): merchant, date, total, currency and category from OCR text.

public struct ParsedReceipt: Hashable, Sendable {
    public let merchant: String, date: LocalDate?, total: Double?, currency: String, category: String
}

public enum ReceiptParser {
    public static func parse(_ text: String) -> ParsedReceipt {
        let lines = text.components(separatedBy: CharacterSet.newlines).map { $0.trimmed }.filter { !$0.isEmpty }
        let currency = detectCurrency(text)
        return ParsedReceipt(merchant: merchant(lines), date: date(text, currency), total: total(lines), currency: currency, category: category(text))
    }

    private static let SEPS = Rx("[.,]")
    /// "1,250.00", "1.250,50", "3,480", "12.5" -> number. A separator followed by exactly 3 digits is a thousands separator.
    public static func toAmount(_ token: String) -> Double? {
        var s = token.trimmed
        while let l = s.last, l == "." || l == "," { s.removeLast() }
        if s.isEmpty { return nil }
        let chars = Array(s)
        guard let dec = chars.lastIndex(where: { $0 == "." || $0 == "," }) else { return Double(s) }
        let after = chars.count - dec - 1
        let cleaned = (1...2).contains(after) ? SEPS.replace(String(chars[..<dec]), "") + "." + String(chars[(dec + 1)...]) : SEPS.replace(s, "")
        return Double(cleaned)
    }

    private static let NUMBER = Rx("\\d[\\d.,]*")
    private static func amountsIn(_ line: String) -> [(String, Double)] {
        NUMBER.findAll(line).compactMap { m in
            if m.start > 0, let c = line.utf16Sub(m.start - 1, m.start).first, c.isLetter { return nil }
            var v = m.value; while let l = v.last, l == "." || l == "," { v.removeLast() }
            return toAmount(m.value).map { (v, $0) }
        }
    }
    private static let TWO_DEC = Rx("[.,]\\d{2}$")
    private static func hasTwoDecimals(_ t: String) -> Bool { TWO_DEC.containsMatch(in: t) }

    private static let STRONG = ["grand total", "total due", "amount due", "balance due", "total amount", "amount payable", "net total", "total payable", "total to pay"]
    private static let WEAK = ["total", "amount", "balance", "合計", "合计", "總計", "总计"]
    private static let NOT_TOTAL = ["subtotal", "sub total", "sub-total", "change", "cash", "tender", "tip", "discount", "total items", "total qty", "item", "gratuity"]
    private static let CARD_LINE = ["visa", "mastercard", "amex", "american express", "discover", "jcb", "unionpay",
                                    "card no", "card num", "card #", "card ending", "acct ending", "account ending", "ending in", "last 4", "last four", "xxxx", "****"]

    private static func pick(_ list: [(String, Double)]) -> Double? {
        if list.isEmpty { return nil }
        let dec = list.filter { hasTwoDecimals($0.0) }
        return (dec.isEmpty ? list : dec).map { $0.1 }.max()
    }
    private static func looksLikeCardLine(_ line: String) -> Bool { let l = line.lowercased(); return CARD_LINE.contains { l.contains($0) } }

    private static let LABEL_ONLY = Rx("(?i)^(check|chk|table|room|guest|order|ticket|invoice|receipt|phone|tel|server|cashier)\\b")
    private static let TIP_GUIDE = Rx("\\d{1,2}\\s?%")

    /// 5.13.1/5.13.2: never a check/table number, never just the tip; bill + tip when the tip is there.
    public static func total(_ lines: [String]) -> Double? {
        let hasCents = lines.contains { amountsIn($0).contains { hasTwoDecimals($0.0) } }
        func usable(_ l: [(String, Double)]) -> [(String, Double)] { hasCents ? l.filter { hasTwoDecimals($0.0) } : l }
        func scan(_ words: [String]) -> Double? {
            var found: Double? = nil
            for (i, l) in lines.enumerated() {
                let lc = l.lowercased()
                if !words.contains(where: { lc.contains($0) }) || NOT_TOTAL.contains(where: { lc.contains($0) }) || looksLikeCardLine(l) { continue }
                let next = lines.getOrNil(i + 1).flatMap { (looksLikeCardLine($0) || LABEL_ONLY.containsMatch(in: $0)) ? nil : $0 }
                let here = pick(usable(amountsIn(l))) ?? next.flatMap { pick(usable(amountsIn($0))) }
                if let h = here, h > 0 { found = max(found ?? 0, h) }
            }
            return found
        }
        if let base = scan(STRONG) ?? scan(WEAK) { return withTip(lines, base) }
        return pick(lines.filter { !TIP_GUIDE.containsMatch(in: $0) }.flatMap { amountsIn($0) }.filter { hasTwoDecimals($0.0) })
    }

    private static let TIP_WORD = Rx("(?i)\\b(gratuity|tip)\\b"), TIP_LINE = Rx("(?i)^\\s*(gratuity|tip)\\b")
    private static func withTip(_ lines: [String], _ base: Double) -> Double {
        if !lines.contains(where: { TIP_WORD.containsMatch(in: $0) }) { return base }
        let money = lines.filter { !TIP_GUIDE.containsMatch(in: $0) && !looksLikeCardLine($0) }.flatMap { amountsIn($0) }.filter { hasTwoDecimals($0.0) }.map { $0.1 }
        func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }
        var sums: [Double] = []
        for i in money.indices { for j in money.indices where j != i {
            let bill = money[i], tip = money[j]
            if tip >= bill { continue }
            if let v = money.enumerated().first(where: { $0.offset != i && $0.offset != j && near($0.element, bill + tip) })?.element { sums.append(v) }
        } }
        if let s = sums.max(), s >= base { return s }
        let tip = lines.first { TIP_LINE.containsMatch(in: $0) }.flatMap { pick(amountsIn($0).filter { hasTwoDecimals($0.0) }) }
        let bill = max(base, money.max() ?? base)
        if let tip, tip < bill { return bill + tip }
        return bill
    }

    public static func detectCurrency(_ text: String) -> String {
        let t = text.uppercased()
        func has(_ k: String...) -> Bool { k.contains { t.contains($0) } }
        if has("NT$", "TWD", "NTD") { return "TWD" }
        if has("PHP", "₱", "PESO") { return "PHP" }
        if has("JPY", "¥", "円", "YEN") { return "JPY" }
        if has("CNY", "RMB", "人民币") { return "CNY" }
        if has("KRW", "₩") { return "KRW" }
        if has("EUR", "€") { return "EUR" }
        if has("GBP", "£") { return "GBP" }
        if has("THB", "฿") { return "THB" }
        if has("SGD", "S$") { return "SGD" }
        if has("HKD", "HK$") { return "HKD" }
        if has("USD", "$") { return "USD" }
        return ""
    }

    private static func ymd(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? { LocalDate.of(y < 100 ? 2000 + y : y, m, d) }
    private static func monthOf(_ name: String) -> Int? { Fmt.monthIndex(short: String(name.lowercased().prefix(3))).flatMap { name.count >= 3 ? $0 : nil } }

    public static func date(_ text: String, _ currency: String) -> LocalDate? {
        for m in Rx("\\b(\\d{4})[-/.](\\d{1,2})[-/.](\\d{1,2})\\b").findAll(text) { if let d = ymd(Int(m.group(1))!, Int(m.group(2))!, Int(m.group(3))!) { return d } }
        for m in Rx("\\b(\\d{1,2})[-/.](\\d{1,2})[-/.](\\d{2,4})\\b").findAll(text) {
            let a = Int(m.group(1))!, b = Int(m.group(2))!, y = Int(m.group(3))!
            let monthFirst = a > 12 ? false : (b > 12 ? true : (currency == "USD" || currency == ""))
            if let d = monthFirst ? ymd(y, a, b) : ymd(y, b, a) { return d }
        }
        for m in Rx("\\b([A-Za-z]{3,9})\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?,?\\s+(\\d{4})\\b").findAll(text) {
            if let mo = monthOf(m.group(1)), let d = ymd(Int(m.group(3))!, mo, Int(m.group(2))!) { return d }
        }
        for m in Rx("\\b(\\d{1,2})\\s+([A-Za-z]{3,9})\\.?,?\\s+(\\d{4})\\b").findAll(text) {
            if let mo = monthOf(m.group(2)), let d = ymd(Int(m.group(3))!, mo, Int(m.group(1))!) { return d }
        }
        return nil
    }

    private static let SKIP = Rx("(?i)(receipt|invoice|\\btel\\b|phone|www\\.|http|@|\\bdate\\b|order|table|server|cashier|welcome|thank|tin[:\\s]|vat reg)")
    public static func merchant(_ lines: [String]) -> String {
        guard let line = lines.prefix(8).first(where: { l in
            let letters = l.filter { $0.isLetter }.count
            return letters >= 3 && letters * 2 >= l.count && !SKIP.containsMatch(in: l)
        }) else { return "" }
        let t = line.take(60).trimmed
        if t.contains(where: { $0.isLowercase }) { return t }
        return t.lowercased().split(separator: " ", omittingEmptySubsequences: false).map { String($0).capitalizedFirst }.joined(separator: " ")
    }

    private static let CATEGORY_WORDS: [(String, [String])] = [
        ("Lodging", ["hotel", "resort", "hostel", "lodge", "inn ", "guest house", "homestay", "airbnb", "room charge"]),
        ("Transport", ["taxi", "grab", "uber", "bolt", "ferry", "train", "railway", "metro", "bus ", "fuel", "gasoline", "petrol", "parking", "toll", "airline", "airways", "airport", "car rental", "tricycle"]),
        ("Food", ["restaurant", "cafe", "café", "coffee", "bar ", "grill", "kitchen", "bakery", "pizza", "burger", "dining", "bistro", "eatery", "noodle", "ramen", "sushi", "tea", "jollibee", "mcdonald", "starbucks", "food", "dine-in", "dine in", "menu"]),
        ("Activity", ["tour", "admission", "entrance", "museum", "national park", "spa", "massage", "ticket", "excursion", "snorkel", "diving"]),
        ("Shopping", ["mart", "mall", "store", "shop", "supermarket", "market", "7-eleven", "pharmacy", "drugstore", "boutique", "souvenir"]),
    ]
    private static let RESTAURANT_CHECK = ["table", "gratuity", "tip", "server", "guests", "covers"]

    public static func category(_ text: String) -> String {
        let t = " " + text.lowercased() + " "
        if RESTAURANT_CHECK.filter({ t.contains($0) }).count >= 2 { return "Food" }
        return CATEGORY_WORDS.first { $0.1.contains { t.contains($0) } }?.0 ?? "Other"
    }
}
