import Foundation

// Port of data/SheetParser.kt: the Events / Lodging tabs.
public enum SheetParser {
    struct Table {
        let header: [String: Int]
        let data: [[String]]
        init(_ rows: [[String]]) {
            var h: [String: Int] = [:]
            for (i, s) in (rows.first ?? []).enumerated() {
                let k = String(s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "#" })
                h[k] = i   // last wins, like Kotlin's toMap()
            }
            header = h; data = Array(rows.dropFirst())
        }
        func has(_ names: String...) -> Bool { names.contains { header[$0] != nil } }
        func get(_ row: [String], _ names: String...) -> String {
            for n in names { if let i = header[n], i < row.count { return row[i].trimmed } }
            return ""
        }
    }

    public static func parseEvents(_ rows: [[String]], _ warnings: inout [String], approxRows: Bool = false) throws -> [EventEntity] {
        let t = Table(rows)
        guard t.has("date") && t.has("title") else { throw KLError("Events tab not found or headers changed (need Date and Title columns).") }
        var out: [EventEntity] = []
        var seen = Set<String>()
        for (idx, r) in t.data.enumerated() {
            let title = t.get(r, "title"), dateStr = t.get(r, "date")
            if title.isBlank && dateStr.isBlank { continue }
            guard let date = parseDate(dateStr) else { warnings.append("Events row \(idx + 2)\(approxNote(approxRows)) skipped: bad date \"\(dateStr)\""); continue }
            let start = parseTime(t.get(r, "starttime", "time"))
            let end = parseTime(t.get(r, "endtime"))
            let flight = t.get(r, "flight#", "flight", "flightnumber").replacingOccurrences(of: " ", with: "").uppercased()
            var id = "e" + "\(date)|\(start?.description ?? "null")|\(title)".javaHashHex
            var n = 1
            while !seen.insert(id).inserted { id = id.substringBefore("_") + "_\(n)"; n += 1 }
            let statusRaw = t.get(r, "status").trimmed
            out.append(EventEntity(
                id: id, date: date.description, startTime: start?.description, endTime: end?.description,
                type: t.get(r, "type").ifBlank(flight.isNotBlank ? "Flight" : "Event"),
                title: title.ifBlank("(untitled)"), location: t.get(r, "location"), address: t.get(r, "address"), flight: flight,
                confirmation: t.get(r, "confirmation#", "confirmation"), cost: parseMoney(t.get(r, "cost")),
                transport: t.get(r, "transport"), notes: t.get(r, "notes"),
                seat: t.get(r, "seat", "seats", "seatnumber", "seatno"),
                aircraft: t.get(r, "aircraft", "plane", "planetype", "aircrafttype"),
                cabin: t.get(r, "cabin", "class", "cabinclass", "travelclass"),
                currency: currencyOf(t.get(r, "currency").ifBlank(t.has("currency") ? "" : (r.getOrNil(15) ?? "")), t.get(r, "cost")),
                paid: parseDate(t.get(r, "paid", "paidon", "datepaid").ifBlank(t.has("paid") ? "" : (r.getOrNil(16) ?? "")))?.description ?? "",
                status: (statusRaw.equalsIgnoreCase("skipped") || statusRaw.equalsIgnoreCase("didn't do") || statusRaw.equalsIgnoreCase("did not do")) ? "Skipped" : ""))
        }
        return out
    }

    public static func parseHotels(_ rows: [[String]], _ warnings: inout [String], approxRows: Bool = false) throws -> [HotelEntity] {
        let t = Table(rows)
        guard t.has("lodgingname", "lodging", "hotelname", "name") && t.has("checkindate") else { throw KLError("Lodging tab headers not found.") }
        var out: [HotelEntity] = []
        var seen = Set<String>()
        for (idx, r) in t.data.enumerated() {
            let name = t.get(r, "lodgingname", "lodging", "hotelname", "name")
            if name.isBlank { continue }
            guard let inD = parseDate(t.get(r, "checkindate")), let outD = parseDate(t.get(r, "checkoutdate")) else {
                warnings.append("Lodging row \(idx + 2)\(approxNote(approxRows)) skipped: bad check-in/out date"); continue
            }
            var id = "h" + "\(name)|\(inD)".javaHashHex
            var n = 1
            while !seen.insert(id).inserted { id = id.substringBefore("_") + "_\(n)"; n += 1 }
            out.append(HotelEntity(
                id: id, name: name, address: t.get(r, "address"),
                checkInDate: inD.description, checkInTime: parseTime(t.get(r, "checkintime"))?.description,
                checkOutDate: outD.description, checkOutTime: parseTime(t.get(r, "checkouttime"))?.description,
                confirmation: t.get(r, "confirmation#", "confirmation"), phone: t.get(r, "phone"),
                cost: parseMoney(t.get(r, "cost")), notes: t.get(r, "notes"),
                website: t.get(r, "website", "url", "link"),
                currency: currencyOf(t.get(r, "currency").ifBlank(t.has("currency") ? "" : (r.getOrNil(12) ?? "")), t.get(r, "cost")),
                paid: parseDate(t.get(r, "paid", "paidon", "datepaid").ifBlank(t.has("paid") ? "" : (r.getOrNil(13) ?? "")))?.description ?? ""))
        }
        return out
    }

    private static let SHEETS_SERIAL = Rx("^[1-9]\\d{4}(\\.\\d+)?$")
    private static let SHEETS_EPOCH = LocalDate(1899, 12, 30)

    // "yyyy-MM-dd", "M/d/yyyy", "M/d/yy", "MM/dd/yyyy", "MMM d, yyyy", "MMMM d, yyyy", "d-MMM-yyyy", "d MMM yyyy",
    // "EEE, MMM d, yyyy", "EEEE, MMMM d, yyyy" (case-insensitive, US English), matched strictly like java.time.
    private static let D_ISO = Rx("^(\\d{4})-(\\d{2})-(\\d{2})$")
    private static let D_US = Rx("^(\\d{1,2})/(\\d{1,2})/(\\d{4}|\\d{2})$")
    private static let D_MON = Rx("^(?:(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*, )?([a-z]+) (\\d{1,2}), (\\d{4})$", ignoreCase: true)
    private static let D_DMY = Rx("^(\\d{1,2})[- ]([a-z]{3}) ?-?(\\d{4})$", ignoreCase: true)

    public static func parseDate(_ s: String) -> LocalDate? {
        let v = s.trimmed
        if v.isEmpty { return nil }
        if SHEETS_SERIAL.matches(v), let n = Int(v.substringBefore(".")) { return SHEETS_EPOCH.plusDays(n) }
        if let m = D_ISO.find(v) { return LocalDate.of(Int(m.group(1))!, Int(m.group(2))!, Int(m.group(3))!) }
        if let m = D_US.find(v) {
            var y = Int(m.group(3))!
            if m.group(3).count == 2 { y += 2000 }   // java "yy" = 2000-2099
            return LocalDate.of(y, Int(m.group(1))!, Int(m.group(2))!)
        }
        if let m = D_MON.find(v) {
            let name = m.group(1).lowercased()
            let mi = Fmt.monthsLong.firstIndex { $0.lowercased() == name } ?? Fmt.monthsShort.firstIndex { $0.lowercased() == name }
            guard let mi else { return nil }
            return LocalDate.of(Int(m.group(3))!, mi + 1, Int(m.group(2))!)
        }
        if let m = D_DMY.find(v), let mi = Fmt.monthIndex(short: m.group(2)) {
            let sep = v.contains("-") ? "-" : " "
            guard v == "\(m.group(1))\(sep)\(m.group(2))\(sep)\(m.group(3))" else { return nil }
            return LocalDate.of(Int(m.group(3))!, mi, Int(m.group(1))!)
        }
        return nil
    }

    private static let AMPM_DOTS = Rx("([ap])\\.?m\\.?$", ignoreCase: true)
    private static let AMPM_SPACE = Rx("(\\d)([ap]m)$", ignoreCase: true)
    private static let FRACTION = Rx("^0?\\.\\d+$")
    // "h:mm a", "h:mm:ss a", "H:mm", "H:mm:ss", "h a", "ha", "h:mma"
    private static let T12 = Rx("^(\\d{1,2})(?::(\\d{2}))?(?::(\\d{2}))? ?([ap]m)$", ignoreCase: true)
    private static let T24 = Rx("^(\\d{1,2}):(\\d{2})(?::(\\d{2}))?$")

    public static func parseTime(_ s: String) -> LocalTime? {
        let v = AMPM_SPACE.replace(AMPM_DOTS.replace(s.trimmed, "$1m"), "$1 $2")
        if v.isEmpty { return nil }
        if FRACTION.matches(v), let d = Double(v) {
            let minutes = Int((d * 24 * 60).rounded())
            if (0..<(24 * 60)).contains(minutes) { return LocalTime(minutes / 60, minutes % 60) }
        }
        if let m = T12.find(v) {
            let h = Int(m.group(1))!, mi = Int(m.group(2).ifEmpty("0"))!
            if (1...12).contains(h), (0...59).contains(mi) {
                let pm = m.group(4).lowercased() == "pm"
                return LocalTime((h % 12) + (pm ? 12 : 0), mi)
            }
        }
        if let m = T24.find(v), let t = LocalTime.of(Int(m.group(1))!, Int(m.group(2))!) { return t }
        if let t = Normalize.time(s), let m = T12.find(t) {
            let h = Int(m.group(1))!, mi = Int(m.group(2))!
            return LocalTime((h % 12) + (m.group(4).lowercased() == "pm" ? 12 : 0), mi)
        }
        return nil
    }

    private static func currencyOf(_ column: String, _ cost: String) -> String {
        let c = Money.code(column)
        return Money.isCode(c) ? c : Money.detect(cost)
    }

    private static let NOT_MONEY = Rx("[^0-9.\\-]")
    static func parseMoney(_ s: String) -> Double? { Double(NOT_MONEY.replace(s, "")) }

    private static func approxNote(_ approx: Bool) -> String {
        approx ? " (row number approximate -- synced via the fallback export, which renumbers rows)" : ""
    }
}
