import Foundation

// Ports of net/Airlines.kt, net/TransportImages.kt and the pure part of data/ConfirmShots.kt.

public enum Airlines {
    public struct Airline: Hashable, Sendable { public let name: String, url: String }

    public static func photoName(_ flight: String) -> String? { code(flight).map { PHOTO_NAMES[$0] ?? $0 } }

    private static let CODE = Rx("^([A-Z0-9]{2})\\d{1,4}[A-Z]?$")
    /// "BR49" -> "BR", "5J521" -> "5J".
    public static func code(_ flight: String) -> String? { CODE.find(flight.trimmed.uppercased())?.group(1) }

    public static func allianceOf(_ flight: String) -> Alliance? { code(flight).flatMap { ALLIANCE[$0] } }

    public static func forFlight(_ flight: String) -> Airline {
        let c = code(flight)
        if let c, let k = KNOWN[c] { return k }
        return Airline(name: c ?? "the airline", url: "https://www.google.com/search?q=" + WebLink.enc("\(c ?? flight) airline manage booking seat map"))
    }

    private static let SEATMAPS: [String: (slug: String, planes: [(String, String)])] = [
        "BR": ("br-eva-air", [("777-300", "boeing-777-300er"), ("787-10", "boeing-787-10"), ("787-9", "boeing-787-9"),
                              ("a321", "airbus-a321"), ("a330-300", "airbus-a330-300"), ("a330", "airbus-a330-300")]),
        "PR": ("pr-pal", [("777-300", "boeing-777-300er"), ("a321neo", "airbus-a321neo"), ("a321", "airbus-a321"), ("a320", "airbus-a320"),
                          ("a330", "airbus-a330-300"), ("a350-1000", "airbus-a350-1000"), ("a350", "airbus-a350-900"),
                          ("dash8", "de-havilland-dash-8-q400"), ("q400", "de-havilland-dash-8-q400")]),
        "5J": ("5j-cebu-pacific-air", [("a320neo", "airbus-a320neo"), ("a320", "airbus-a320"), ("a321neo", "airbus-a321neo"), ("a321", "airbus-a321"),
                                       ("a330-900", "airbus-a330-900neo"), ("a330", "airbus-a330-300"), ("atr72", "atr-72-600")]),
        "DG": ("dg-cebgo", [("atr72", "atr-72-600")]),
    ]
    private static let SPACE_UNDERSCORE = Rx("[\\s_]")

    public static func seatMapsUrl(_ flight: String, _ aircraft: String) -> String {
        let home = "https://seatmaps.com"
        guard let c = code(flight), let a = SEATMAPS[c] else { return "\(home)/" }
        let plane = SPACE_UNDERSCORE.replace(aircraft.lowercased(), "")
        let page = a.planes.first { plane.contains($0.0) }?.1
        return "\(home)/airlines/\(a.slug)/" + (page.map { "\($0)/" } ?? "")
    }

    public static func ownLoungeWords(_ flight: String) -> [String] {
        switch code(flight) {
        case "BR": ["eva", "infinity", "the star"]
        case "PR": ["philippine", "mabuhay"]
        case "DG", "5J": ["cebu pacific"]
        default: []
        }
    }

    private static let REF = Rx("\\b[A-Z0-9]{6}\\b")
    public static func firstReference(_ confirmation: String) -> String? { REF.find(confirmation.uppercased())?.value }
}

public enum TransportImages {
    public struct Step: Hashable, Sendable { public let query: String, must: [String], label: String }
    public struct Plan: Hashable, Sendable { public let key: String, steps: [Step] }
    public enum Source: Hashable, Sendable { case none, myVehicle, search(Plan) }
    public struct Candidate: Hashable, Sendable {
        public let title: String, thumbUrl: String, width: Int, height: Int, mime: String, artist: String?, license: String?, pageUrl: String?, index: Int
    }

    static let NEGATIVE: Set<String> = ["interior", "cabin", "seat", "seats", "lounge", "cockpit", "logo", "logos", "map", "maps", "route", "routes", "diagram", "drawing",
        "crash", "accident", "wreck", "fire", "blueprint", "schematic", "poster", "ticket", "timetable", "menu", "meal", "crew", "uniform",
        "model", "toy", "cutaway", "painting", "screenshot", "flag", "stamp", "badge", "emblem", "livery", "sketch", "engine", "tail"]
    static let IMAGE_MIME: Set<String> = ["image/jpeg", "image/png", "image/webp"]
    static let MAKERS: Set<String> = ["boeing", "airbus", "embraer", "bombardier", "de", "havilland", "canada", "canadair", "mcdonnell", "douglas"]

    public static func norm(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private static let NON_AN = Rx("[^a-z0-9]+")
    static func words(_ s: String) -> [String] { NON_AN.split(s.lowercased()).filter { !$0.isEmpty } }

    static func planeKey(_ aircraft: String) -> String { words(aircraft).filter { !MAKERS.contains($0) }.joined() }
    private static let KEEP = Rx("[^a-z0-9-]"), WS = Rx("\\s+")
    private static let FAMILY = Rx("^(?:a\\d{3}|\\d{3}|atr\\d{2}|dash\\d+|dhc\\d+|[eq]\\d{3}|crj\\d+)")
    static func planeFamily(_ aircraft: String) -> String {
        let first = KEEP.replace(WS.split(aircraft.lowercased()).filter { !MAKERS.contains(KEEP.replace($0, "")) }.joined(), "")
        return FAMILY.find(first)?.value ?? first.substringBefore("-")
    }

    static let FERRY_WORDS: Set<String> = ["ferry", "boat", "ship", "catamaran", "speedboat", "cruise", "ferries", "fastcraft", "seajet", "ocean"]
    static let TRAIN_WORDS: Set<String> = ["train", "rail", "railway", "metro", "subway", "shinkansen", "tram", "mrt", "lrt", "skytrain", "amtrak"]
    static let BUS_WORDS: Set<String> = ["bus", "coach"]
    static let LOCAL_WORDS: [(String, String)] = [("tricycle", "Tricycle"), ("jeepney", "Jeepney"), ("tuk", "Tuk-tuk"), ("rickshaw", "Rickshaw")]
    static let DRIVE_WORDS: Set<String> = ["drive", "driving", "car", "rental", "selfdrive"]
    static let SKIP_WORDS: Set<String> = ["taxi", "grab", "uber", "lyft", "rideshare", "ride", "cab", "walk", "van", "shuttle", "transfer"]
    static let KNOWN_OPERATORS = ["OceanJet", "2GO", "Cokaliong", "Weesam Express", "Montenegro Lines", "Lite Ferries", "Starlite", "Fast Cat", "SuperCat", "Bluewater"]

    static func operatorOf(_ item: TripItem) -> String? {
        if let k = KNOWN_OPERATORS.first(where: { item.title.containsIgnoreCase($0) || item.transport.containsIgnoreCase($0) }) { return k }
        let tail = item.title.substringAfterLast(",", missing: "").trimmed
        return tail.isNotBlank && tail.split(separator: " ", omittingEmptySubsequences: false).count <= 3 && !tail.contains("→") && !tail.contains(">") ? tail : nil
    }

    public static func forItem(_ item: TripItem, livePlane: String? = nil) -> Source {
        if item.isFlight { return flightPlan(item, item.aircraft.ifBlank(livePlane ?? "")) }
        if !Categories.isTransport(item) { return .none }
        let set = Set(words(item.type + " " + item.title + " " + item.transport))
        if !set.isDisjoint(with: ["drive", "driving", "selfdrive"]) || (!set.isDisjoint(with: DRIVE_WORDS) && set.isDisjoint(with: SKIP_WORDS)) { return .myVehicle }
        if !set.isDisjoint(with: ["taxi", "grab", "uber", "lyft", "rideshare", "cab"]) { return .none }
        let op = operatorOf(item)
        if !set.isDisjoint(with: FERRY_WORDS) {
            var steps: [Step] = []
            if let op { steps.append(Step(query: "\(op) ferry", must: [norm(op)], label: "\(op) ferry")); steps.append(Step(query: op, must: [norm(op)], label: "\(op) ferry")) }
            steps.append(Step(query: "ferry boat", must: ["ferry"], label: "Ferry (example)"))
            return .search(Plan(key: "ferry|\((op ?? "").lowercased())", steps: steps))
        }
        if !set.isDisjoint(with: TRAIN_WORDS) {
            let name = words(item.title + " " + item.transport).first { ["shinkansen", "amtrak", "skytrain", "mrt", "lrt", "metro", "subway", "tram"].contains($0) }
            var steps: [Step] = []
            if let name { steps.append(Step(query: name, must: [name], label: "\(name) (example)")) }
            steps.append(Step(query: "passenger train", must: ["train"], label: "Train (example)"))
            return .search(Plan(key: "train|\(name ?? "")", steps: steps))
        }
        if !set.isDisjoint(with: BUS_WORDS) { return .search(Plan(key: "bus", steps: [Step(query: "intercity bus", must: ["bus"], label: "Bus (example)")])) }
        if let (k, label) = LOCAL_WORDS.first(where: { set.contains($0.0) }) {
            return .search(Plan(key: "local|\(k)", steps: [Step(query: label, must: [k], label: "\(label) (example)")]))
        }
        return .none
    }

    static func flightPlan(_ item: TripItem, _ plane: String) -> Source {
        guard let airline = Airlines.photoName(item.flight), airline.count > 2 else { return plane.isBlank ? .none : planePlan(plane) }
        if plane.isBlank { return .search(Plan(key: "air|\(airline.lowercased())", steps: [Step(query: "\(airline) aircraft", must: [norm(airline)], label: "\(airline) aircraft (example)")])) }
        let key = planeKey(plane), fam = planeFamily(plane)
        var steps = [Step(query: "\(airline) \(plane)", must: [norm(airline), key], label: "\(airline) \(plane)")]
        if fam != key && fam.count >= 3 { steps.append(Step(query: "\(airline) \(plane)".replacingOccurrences(of: plane, with: fam), must: [norm(airline), fam], label: "\(airline) \(plane)")) }
        steps.append(Step(query: plane, must: [key], label: "\(plane) (example)"))
        steps.append(Step(query: "\(airline) aircraft", must: [norm(airline)], label: "\(airline) aircraft (example)"))
        return .search(Plan(key: "air|\(airline.lowercased())|\(key)", steps: steps))
    }
    static func planePlan(_ plane: String) -> Source {
        .search(Plan(key: "plane|\(planeKey(plane))", steps: [Step(query: plane, must: [planeKey(plane)], label: "\(plane) (example)")]))
    }

    private static let YEAR = Rx("(19|20)\\d\\d")
    public static func vehiclePlan(_ text: String) -> Plan? {
        let w = words(text); if w.isEmpty { return nil }
        let short = Array(w.filter { !YEAR.matches($0) }.prefix(2))
        var steps = [Step(query: text.trimmed, must: w, label: text.trimmed)]
        if !short.isEmpty && short != w { steps.append(Step(query: short.joined(separator: " "), must: short, label: text.trimmed)) }
        return Plan(key: "veh|" + w.joined(), steps: steps)
    }

    private static let TAG = Rx("<[^>]*>")
    public static func parseResults(_ json: String) -> [Candidate] {
        guard let root = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let pages = (root["query"] as? [String: Any])?["pages"] as? [String: Any] else { return [] }
        var out: [Candidate] = []
        for (_, pv) in pages {
            guard let p = pv as? [String: Any], let ii = (p["imageinfo"] as? [[String: Any]])?.first else { continue }
            let thumb = (ii["thumburl"] as? String ?? "").ifBlank(ii["url"] as? String ?? "")
            guard thumb.hasPrefix("https://") else { continue }
            let meta = ii["extmetadata"] as? [String: Any]
            func m(_ n: String) -> String? {
                guard let v = (meta?[n] as? [String: Any])?["value"] as? String else { return nil }
                let t = TAG.replace(v, "").trimmed; return t.isBlank ? nil : t
            }
            let desc = ii["descriptionurl"] as? String ?? ""
            out.append(Candidate(title: (p["title"] as? String ?? "").removingPrefix("File:"), thumbUrl: thumb,
                                 width: (ii["width"] as? NSNumber)?.intValue ?? 0, height: (ii["height"] as? NSNumber)?.intValue ?? 0,
                                 mime: ii["mime"] as? String ?? "", artist: m("Artist"), license: m("LicenseShortName"),
                                 pageUrl: desc.hasPrefix("https://") ? desc : nil, index: (p["index"] as? NSNumber)?.intValue ?? 999))
        }
        return out.stableSorted { $0.index < $1.index }
    }

    public static func pick(_ all: [Candidate], _ step: Step) -> Candidate? {
        all.filter { IMAGE_MIME.contains($0.mime) && $0.width >= 600 }
            .filter { words($0.title).allSatisfy { !NEGATIVE.contains($0) } }
            .filter { c in let t = norm(c.title); return step.must.allSatisfy { t.contains($0) } }
            .stableSorted { a, b in
                let la = a.width >= a.height ? 0 : 1, lb = b.width >= b.height ? 0 : 1
                return la != lb ? la < lb : a.index < b.index
            }.first
    }

    public static func credit(_ c: Candidate) -> String { [c.artist?.take(60), c.license, "Wikimedia Commons"].compactMap { $0 }.joined(separator: " · ") }
}

/// Booking-confirmation screenshots: kept on the phone only, per trip, under a key that survives row edits.
public enum ConfirmShots {
    public static let MAX_PER_ITEM = 10
    public static let MAX_PX = 2560

    public static func key(_ confirmation: String, _ itemId: String) -> String {
        let conf = String(confirmation.uppercased().filter { $0.isLetter || $0.isNumber })
        let base = conf.count >= 4 ? "c:\(conf)" : "i:" + itemId.removingSuffix("_in").removingSuffix("_out")
        return SHA1.hex(Array(base.utf8)).take(20)
    }
    public static func key(_ item: TripItem) -> String { key(item.confirmation, item.id) }
    public static func key(_ h: HotelEntity) -> String { key(h.confirmation, h.id) }
}

/// Minimal SHA-1 (CryptoKit isn't on Linux, where the core is tested). Used only for file-folder names.
public enum SHA1 {
    public static func hex(_ message: [UInt8]) -> String {
        var h0: UInt32 = 0x67452301, h1: UInt32 = 0xEFCDAB89, h2: UInt32 = 0x98BADCFE, h3: UInt32 = 0x10325476, h4: UInt32 = 0xC3D2E1F0
        var m = message; let ml = UInt64(message.count) * 8
        m.append(0x80); while m.count % 64 != 56 { m.append(0) }
        for i in (0..<8).reversed() { m.append(UInt8((ml >> (UInt64(i) * 8)) & 0xff)) }
        for chunk in stride(from: 0, to: m.count, by: 64) {
            var w = [UInt32](repeating: 0, count: 80)
            for i in 0..<16 { w[i] = (0..<4).reduce(0) { $0 << 8 | UInt32(m[chunk + i * 4 + $1]) } }
            for i in 16..<80 { let x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]; w[i] = (x << 1) | (x >> 31) }
            var a = h0, b = h1, c = h2, d = h3, e = h4
            for i in 0..<80 {
                let (f, k): (UInt32, UInt32) = i < 20 ? ((b & c) | (~b & d), 0x5A827999) : i < 40 ? (b ^ c ^ d, 0x6ED9EBA1)
                    : i < 60 ? ((b & c) | (b & d) | (c & d), 0x8F1BBCDC) : (b ^ c ^ d, 0xCA62C1D6)
                let t = ((a << 5) | (a >> 27)) &+ f &+ e &+ k &+ w[i]
                e = d; d = c; c = (b << 30) | (b >> 2); b = a; a = t
            }
            h0 = h0 &+ a; h1 = h1 &+ b; h2 = h2 &+ c; h3 = h3 &+ d; h4 = h4 &+ e
        }
        return [h0, h1, h2, h3, h4].map { String(format: "%08x", $0) }.joined()
    }
}
