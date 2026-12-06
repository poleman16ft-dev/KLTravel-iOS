import Foundation

// Ports of the Android project's shared/ module (Csv, Seats, Lounge programs) and small sheet helpers.

/// Minimal RFC-4180 CSV parser (quotes, escaped quotes, CRLF, newlines inside quotes).
public enum Csv {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var inQuotes = false
        let s = Array(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        // Work on unicode scalars so "\r\n" isn't merged into one Character.
        let scalars = Array(String(s).unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < scalars.count && scalars[i + 1] == "\"" { cell.unicodeScalars.append("\""); i += 1 } else { inQuotes = false }
                } else { cell.unicodeScalars.append(c) }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(cell); cell = ""
                case "\r": break
                case "\n": row.append(cell); cell = ""; rows.append(row); row = []
                default: cell.unicodeScalars.append(c)
                }
            }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }
}

public struct SeatEntry: Hashable, Sendable { public let who: String; public let seat: String }

public enum Seats {
    private static let SEAT = Rx("\\b(\\d{1,3}[A-Za-z])\\b")
    private static let SPLIT = Rx("[/;,&\\n]|\\band\\b", ignoreCase: true)
    /// "Luis 3C / Sabrina 3D", "Luis: 3C; Sabrina: 3D", "3C, 3D" or "6K" -> one entry per seat.
    public static func parse(_ text: String) -> [SeatEntry] {
        SPLIT.split(text).map { $0.trimmed }.filter { !$0.isEmpty }.map { part in
            guard let m = SEAT.find(part) else { return SeatEntry(who: "", seat: part) }
            var rest = part; rest.removeSubrange(m.range)
            let trimSet = CharacterSet(charactersIn: ":-()–— ")
            return SeatEntry(who: rest.trimmed.trimmingCharacters(in: trimSet).trimmed, seat: m.group(1).uppercased())
        }
    }
    public static func summary(_ text: String) -> String {
        parse(text).map { ($0.who.isBlank ? "" : $0.who + " ") + $0.seat }.joined(separator: ", ")
    }
}

public enum Alliance: String, CaseIterable, Sendable {
    case STAR_ALLIANCE, ONEWORLD, SKYTEAM
    public var label: String { switch self { case .STAR_ALLIANCE: "Star Alliance"; case .ONEWORLD: "oneworld"; case .SKYTEAM: "SkyTeam" } }
}

public enum LoungeProgram: String, CaseIterable, Sendable {
    case PRIORITY_PASS, LOUNGEKEY, DRAGONPASS, PLAZA_PREMIUM, AMEX, CAPITAL_ONE, CHASE, DINERS, AIRLINE_STATUS, BUSINESS_TICKET

    public var label: String {
        switch self {
        case .PRIORITY_PASS: "Priority Pass"; case .LOUNGEKEY: "LoungeKey"; case .DRAGONPASS: "DragonPass"
        case .PLAZA_PREMIUM: "Plaza Premium membership"; case .AMEX: "Amex Platinum / Centurion"; case .CAPITAL_ONE: "Capital One Venture X"
        case .CHASE: "Chase Sapphire Reserve"; case .DINERS: "Diners Club"; case .AIRLINE_STATUS: "Airline status (Star Alliance Gold, oneworld Emerald...)"
        case .BUSINESS_TICKET: "Business / first class ticket"
        }
    }
    private var keywords: [String] {
        switch self {
        case .PRIORITY_PASS: ["plaza premium", "escape lounge", "club aspire", "airport dimensions", "no1 lounge", "minute suites", "priority pass"]
        case .LOUNGEKEY: ["plaza premium", "escape lounge", "club aspire", "airport dimensions", "loungekey"]
        case .DRAGONPASS: ["plaza premium", "club aspire", "dragonpass"]
        case .PLAZA_PREMIUM: ["plaza premium"]
        case .AMEX: ["centurion", "sky club", "escape lounge"]
        case .CAPITAL_ONE: ["capital one lounge", "plaza premium", "priority pass"]
        case .CHASE: ["sapphire lounge", "priority pass", "plaza premium"]
        case .DINERS: ["diners club", "priority pass"]
        case .AIRLINE_STATUS, .BUSINESS_TICKET: []
        }
    }
    public func mayAccept(_ loungeName: String) -> Bool { keywords.contains { loungeName.containsIgnoreCase($0) } }

    private static let ALLIANCE_WORDS: [(String, Alliance)] = [
        ("eva", .STAR_ALLIANCE), ("infinity", .STAR_ALLIANCE), ("the star", .STAR_ALLIANCE), ("star alliance", .STAR_ALLIANCE),
        ("ana ", .STAR_ALLIANCE), ("united", .STAR_ALLIANCE), ("singapore", .STAR_ALLIANCE), ("lufthansa", .STAR_ALLIANCE),
        ("swiss", .STAR_ALLIANCE), ("austrian", .STAR_ALLIANCE), ("turkish", .STAR_ALLIANCE), ("thai", .STAR_ALLIANCE),
        ("asiana", .STAR_ALLIANCE), ("air canada", .STAR_ALLIANCE), ("air china", .STAR_ALLIANCE), ("avianca", .STAR_ALLIANCE), ("copa", .STAR_ALLIANCE),
        ("oneworld", .ONEWORLD), ("american", .ONEWORLD), ("admirals", .ONEWORLD), ("cathay", .ONEWORLD), ("british airways", .ONEWORLD),
        ("qantas", .ONEWORLD), ("qatar", .ONEWORLD), ("jal ", .ONEWORLD), ("sakura", .ONEWORLD), ("malaysia airlines", .ONEWORLD),
        ("alaska", .ONEWORLD), ("finnair", .ONEWORLD), ("iberia", .ONEWORLD), ("hawaiian", .ONEWORLD),
        ("skyteam", .SKYTEAM), ("delta", .SKYTEAM), ("korean air", .SKYTEAM), ("china airlines", .SKYTEAM), ("china eastern", .SKYTEAM),
        ("air france", .SKYTEAM), ("klm", .SKYTEAM), ("aeromexico", .SKYTEAM), ("vietnam airlines", .SKYTEAM), ("garuda", .SKYTEAM), ("sas ", .SKYTEAM),
    ]
    private static let OTHER_AIRLINE_WORDS = ["philippine airlines", "mabuhay", "cebu pacific", "emirates", "etihad"]
    private static let ULTRA_PREMIUM = ["polaris", "hon circle", "first class terminal", "swiss first", "austrian first",
                                        "royal orchid spa", "private room", "concorde room", "premier club", "chelsea lounge"]

    public static func isAirlineLounge(_ name: String) -> Bool {
        ALLIANCE_WORDS.contains { name.containsIgnoreCase($0.0) } || OTHER_AIRLINE_WORDS.contains { name.containsIgnoreCase($0) }
    }
    public static func allianceOfLounge(_ name: String) -> Alliance? { ALLIANCE_WORDS.first { name.containsIgnoreCase($0.0) }?.1 }
    public static func isUltraPremiumLounge(_ name: String) -> Bool { ULTRA_PREMIUM.contains { name.containsIgnoreCase($0) } }

    public static func matches(_ loungeName: String, _ mine: Set<LoungeProgram>, flightAlliance: Alliance? = nil, statusAlliance: Alliance? = nil) -> [LoungeProgram] {
        let nonAirline = LoungeProgram.allCases.filter { mine.contains($0) && $0 != .AIRLINE_STATUS && $0 != .BUSINESS_TICKET && $0.mayAccept(loungeName) }
        let same = flightAlliance != nil && allianceOfLounge(loungeName) == flightAlliance && !isUltraPremiumLounge(loungeName)
        let ticket = same && mine.contains(.BUSINESS_TICKET)
        let status = same && mine.contains(.AIRLINE_STATUS) && (statusAlliance == nil || statusAlliance == flightAlliance)
        return nonAirline + (status ? [.AIRLINE_STATUS] : []) + (ticket ? [.BUSINESS_TICKET] : [])
    }
    public static func isBusinessCabin(_ cabin: String) -> Bool {
        let c = cabin.lowercased()
        if c.isBlank || c.contains("premium") || c.contains("economy") { return false }
        return ["business", "first", "royal laurel", "upper class", "club world", "suite"].contains { c.contains($0) }
    }
    public static func effective(_ saved: Set<LoungeProgram>, _ cabin: String) -> Set<LoungeProgram> {
        isBusinessCabin(cabin) ? saved.union([.BUSINESS_TICKET]) : saved
    }
    public static func decode(_ csv: String) -> Set<LoungeProgram> {
        Set(csv.split(separator: ",", omittingEmptySubsequences: false).compactMap { n in
            var name = n.trimmingCharacters(in: .whitespaces); if name == "AIRLINE" { name = "AIRLINE_STATUS" }
            guard let p = LoungeProgram(rawValue: name), p != .BUSINESS_TICKET else { return nil }
            return p
        })
    }
    public static func encode(_ s: Set<LoungeProgram>) -> String {
        LoungeProgram.allCases.filter { s.contains($0) && $0 != .BUSINESS_TICKET }.map { $0.rawValue }.joined(separator: ",")
    }
}

/// Port of SheetRepository's pure helpers.
public enum SheetLinks {
    private static let D_ID = Rx("/d/([a-zA-Z0-9_-]+)")
    private static let BARE = Rx("^[a-zA-Z0-9_-]{20,}$")
    public static func extractSheetId(_ input: String) -> String? {
        let s = input.trimmed
        if s.isEmpty { return nil }
        if let m = D_ID.find(s) { return m.group(1) }
        return BARE.matches(s) ? s : nil
    }

    private static let LODGING_TABS = ["Lodging", "Hotels"]
    public static func pickLodgingTab(_ gids: [String: String]) -> String? {
        for want in LODGING_TABS { if let k = gids.keys.sorted().first(where: { $0.equalsIgnoreCase(want) }) { return k } }
        return nil
    }
    private static let GID_RE = Rx("\\[\\d+,0,\\\\\"(\\d+)\\\\\",\\[\\{\\\\\"1\\\\\":\\[\\[0,0,\\\\\"([^\"\\\\]+)\\\\\"")
    private static let HTMLVIEW_RE = Rx("items\\.push\\(\\{name: \"((?:[^\"\\\\]|\\\\.)*)\", pageUrl: \"[^\"]*\", gid: \"(-?\\d+)\"")
    private static let HEX = Rx("\\\\x([0-9a-fA-F]{2})"), UNI = Rx("\\\\u([0-9a-fA-F]{4})"), ESC = Rx("\\\\(.)")
    static func unescapeJs(_ s: String) -> String {
        let a = HEX.replace(s) { m in String(Character(UnicodeScalar(UInt32(m.group(1), radix: 16)!)!)) }
        let b = UNI.replace(a) { m in String(Character(UnicodeScalar(UInt32(m.group(1), radix: 16)!) ?? " ")) }
        return ESC.replace(b, "$1")
    }
    /// {tab name -> gid} from the sheet's /edit page, or from the /htmlview page.
    public static func parseGids(_ html: String) -> [String: String] {
        var out: [String: String] = [:]
        for m in GID_RE.findAll(html) { out[m.group(2)] = m.group(1) }
        if out.isEmpty { for m in HTMLVIEW_RE.findAll(html) { out[unescapeJs(m.group(1))] = m.group(2) } }
        return out
    }
}

public enum TravelMode: String, CaseIterable, Sendable {
    case DRIVE, RIDESHARE, TRANSIT, WALK
    public var api: String { switch self { case .DRIVE, .RIDESHARE: "DRIVE"; case .TRANSIT: "TRANSIT"; case .WALK: "WALK" } }
    public var label: String { switch self { case .DRIVE: "Drive"; case .RIDESHARE: "Rideshare"; case .TRANSIT: "Transit"; case .WALK: "Walk" } }
    public static func from(_ s: String) -> TravelMode { TravelMode(rawValue: s) ?? .DRIVE }
    /// The sheet's free-text "Transport" column -> a default mode (nil = no hint).
    public static func hint(_ t: String) -> TravelMode? {
        let x = t.lowercased()
        if x.isBlank { return nil }
        if ["grab", "taxi", "uber", "lyft", "rideshare", "cab"].contains(where: { x.contains($0) }) { return .RIDESHARE }
        if x.contains("walk") { return .WALK }
        if ["bus", "train", "metro", "subway", "transit", "jeepney"].contains(where: { x.contains($0) }) { return .TRANSIT }
        if ["drive", "car", "van", "rental"].contains(where: { x.contains($0) }) { return .DRIVE }
        return nil
    }
}

public struct LatLng: Hashable, Codable, Sendable {
    public let latitude: Double, longitude: Double
    public init(_ lat: Double, _ lng: Double) { latitude = lat; longitude = lng }
}

public enum Polyline {
    /// Standard Google encoded-polyline decoder.
    public static func decode(_ enc: String) -> [LatLng] {
        let b = Array(enc.utf8)
        var out: [LatLng] = [], i = 0, lat = 0, lng = 0
        func next() -> Int? {
            var shift = 0, result = 0, v = 0
            repeat {
                guard i < b.count else { return nil }
                v = Int(b[i]) - 63; i += 1
                result |= (v & 0x1f) << shift; shift += 5
            } while v >= 0x20
            return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
        }
        while i < b.count {
            guard let dl = next(), let dg = next() else { break }
            lat += dl; lng += dg
            out.append(LatLng(Double(lat) / 1e5, Double(lng) / 1e5))
        }
        return out
    }
}
