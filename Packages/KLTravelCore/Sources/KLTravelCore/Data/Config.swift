import Foundation

// Ports of data/MasterConfig.kt, data/Backup.kt, net/Hotels.kt, planner/net/NetRetry.kt (logic),
// net/CheckoutTravel.kt (key) and net/MapsKey.kt (format).

public enum TravelHotels {
    public struct HotelSite: Hashable, Sendable { public let name: String, url: String }
    public static func chainOf(_ name: String) -> HotelSite? {
        let n = name.lowercased()
        return CHAINS.first { $0.0.contains { n.contains($0) } }.map { HotelSite(name: $0.1, url: $0.2) }
    }
    public static func forHotel(_ name: String, website: String = "") -> HotelSite {
        let url = website.trimmed
        if !url.isEmpty {
            let s = url.startsWithIgnoreCase("http://") || url.startsWithIgnoreCase("https://") ? url : "https://" + url
            return HotelSite(name: name.ifBlank("the hotel"), url: s)
        }
        if let c = chainOf(name) { return c }
        let label = name.ifBlank("the hotel")
        return HotelSite(name: label, url: "https://www.google.com/search?q=" + WebLink.enc("\(label) manage reservation"))
    }
}

public enum MapsKey {
    private static let FORMAT = Rx("^[A-Za-z0-9_-]{20,}$")
    public static func isWellFormed(_ k: String) -> Bool { FORMAT.matches(k.trimmed) }
}

public enum CheckoutTravel {
    public static func key(_ out: TripItem, _ flight: TripItem, _ mode: TravelMode) -> String {
        "cotravel_\(out.id)|\(flight.id)|\(mode.rawValue)|" + "\(out.address)>\(flight.address)".javaHashHex
    }
}

// MARK: MasterConfig

public enum MasterConfig {
    public static let SHEET_NAME = "KL Master Config", APP_TAB = "KL Travel", APP_NAME = "KL Travel"
    public static let PROJECTS_HEADERS = ["App", "Package name", "Version", "SHA-1", "Web address", "Cloud project ID", "Play status", "Notes"]
    public static let KEYS_HEADERS = ["Key name", "Used by", "Restrictions", "Value"]
    public static let ACCOUNTS_HEADERS = ["Account", "Type", "Name", "Google account"]
    public static let KEYS_ROWS = [
        ["Google Maps key", APP_NAME, "Routes API, Maps JavaScript API, Places API (New); restrict to the app", "(stored in the KL Travel tab, not here)"],
        ["Flight status key", APP_NAME, "AeroDataBox (RapidAPI) or aviationstack account key", "(stored in the KL Travel tab, not here)"],
    ]
    public static let NOTES = "Keep this sheet Restricted (private). KL Travel reads its own tab after Sign in with Google."
    public static let GOOGLE_ACCOUNT = "google_account", PROJECT_NAME = "project_name", PROJECT_ID = "project_id", PACKAGE_NAME = "package_name"
    public static let SHA1_KEY = "sha1", API_KEY = "api_key", WEB_ADDRESS = "web_address", NOTES_KEY = "notes"
    public static let FLIGHT_PROVIDER = "flight_provider", FLIGHT_KEY = "flight_key", VERSION = "version"
    public static let SETTINGS = [GOOGLE_ACCOUNT, PROJECT_NAME, PROJECT_ID, PACKAGE_NAME, SHA1_KEY, API_KEY, WEB_ADDRESS, NOTES_KEY, FLIGHT_PROVIDER, FLIGHT_KEY, VERSION]
    static let PROVIDERS: Set<String> = ["aerodatabox", "aviationstack"]

    /// Ordered (setting, value) pairs with blank values left out. On iPhone [packageName] is the bundle id and [sha1] is "".
    public static func known(email: String, packageName: String, sha1: String, mapsKey: String, flightProvider: String, flightKey: String,
                             version: String, projectId: String = "") -> [(String, String)] {
        [(GOOGLE_ACCOUNT, email), (PROJECT_NAME, APP_NAME), (PROJECT_ID, projectId), (PACKAGE_NAME, packageName), (SHA1_KEY, sha1),
         (API_KEY, mapsKey), (WEB_ADDRESS, WebLink.BASE), (NOTES_KEY, NOTES), (FLIGHT_PROVIDER, flightKey.isNotBlank ? flightProvider : ""),
         (FLIGHT_KEY, flightKey), (VERSION, version)].filter { $0.1.isNotBlank }
    }

    public static func parse(_ rows: [[String]]) -> [String: String] {
        var m: [String: String] = [:]
        for r in rows {
            let k = (r.getOrNil(0) ?? "").trimmed.lowercased()
            if !k.isEmpty && k != "setting" { m[k] = (r.getOrNil(1) ?? "").trimmed }
        }
        return m
    }

    public struct Field {
        public let setting: String, label: String, current: String, valid: (String) -> Bool, apply: (String) -> Void
        public init(_ setting: String, _ label: String, _ current: String, valid: @escaping (String) -> Bool, apply: @escaping (String) -> Void) {
            self.setting = setting; self.label = label; self.current = current; self.valid = valid; self.apply = apply
        }
    }

    public static func flightKeyValid(_ s: String) -> Bool { s.count >= 8 }
    public static func providerValid(_ s: String) -> Bool { PROVIDERS.contains(s) }

    public static func applyToApp(_ sheet: [String: String], _ fields: [Field], overwrite: Bool) -> [String] {
        fields.compactMap { f in
            let v = (sheet[f.setting] ?? "").trimmed
            if v.isEmpty || !f.valid(v) || v == f.current { return nil }
            if f.current.isNotBlank && !overwrite { return nil }
            f.apply(v); return f.label
        }
    }

    public static func tabWrites(_ tab: String, _ rows: [[String]], _ known: [(String, String)]) -> [(String, [String])] {
        var out: [(String, [String])] = []
        let q = quote(tab)
        if rows.isEmpty { out.append(("\(q)!A1:B1", ["Setting", "Value"])) }
        var next = max(rows.count, 1) + 1
        var have: [String: Int] = [:]
        for (i, r) in rows.enumerated() { let k = (r.getOrNil(0) ?? "").trimmed.lowercased(); if !k.isEmpty { have[k] = i } }
        for (k, v) in known {
            if let i = have[k] {
                if (rows[i].getOrNil(1) ?? "").isBlank { out.append(("\(q)!B\(i + 1)", [v])) }
            } else { out.append(("\(q)!A\(next):B\(next)", [k, v])); next += 1 }
        }
        return out
    }

    public static func projectsWrites(_ rows: [[String]], packageName: String, version: String, sha1: String, projectId: String,
                                      notes: String = "iPhone app + shareable web trip page") -> [(String, [String])] {
        let mine = [APP_NAME, packageName, version, sha1, WebLink.BASE, projectId, "", notes]
        var out: [(String, [String])] = []
        if rows.isEmpty { out.append(("Projects!A1:H1", PROJECTS_HEADERS)) }
        guard let i = rows.firstIndex(where: { ($0.getOrNil(0) ?? "").trimmed.equalsIgnoreCase(APP_NAME) || ($0.getOrNil(1) ?? "").trimmed == packageName }) else {
            let n = max(rows.count, 1) + 1
            out.append(("Projects!A\(n):H\(n)", mine)); return out
        }
        let row = rows[i]
        for (c, v) in mine.enumerated() {
            let cur = (row.getOrNil(c) ?? "").trimmed
            let col = String(UnicodeScalar(UInt8(65 + c)))
            if v.isNotBlank && (cur.isEmpty || (c == 2 && newer(v, cur))) { out.append(("Projects!\(col)\(i + 1)", [v])) }
        }
        return out
    }

    public static func newer(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        let y = b.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let d = (x.getOrNil(i) ?? 0) - (y.getOrNil(i) ?? 0); if d != 0 { return d > 0 } }
        return false
    }

    public static func quote(_ tab: String) -> String { "'" + tab.replacingOccurrences(of: "'", with: "''") + "'" }

    public static func explain(_ code: Int, _ body: String, api: String, email: String) -> String {
        let b = body.lowercased(), who = email.ifBlank("this Google account")
        if code == 0 { return "No internet right now. KL Travel keeps working as it is; tap \"Check my setup sheet\" later." }
        if code == 401 { return "Your Google sign-in has expired. Tap \"Sign in with Google\" again." }
        if b.contains("service_disabled") || b.contains("has not been used") || b.contains("it is disabled") {
            return "The Google \(api) API isn't turned on for KL Travel's Google Cloud project. Turn it on (Google Cloud > APIs & Services > Library > " +
                "Google \(api) API > Enable), wait a minute, then tap \"Check my setup sheet\"."
        }
        if b.contains("insufficient") || b.contains("scope") {
            return "Google didn't give KL Travel permission to see your sheets. Tap \"Sign in with Google\" again and allow access to Google Sheets and Drive."
        }
        if code == 403 || code == 404 {
            return "Your KL Master Config isn't shared with \(who). Sign in with the Google account that owns it (wrong account?), " +
                "or open the sheet in Google Sheets and share it with \(who)."
        }
        if code == 429 { return "Google is busy. Try \"Check my setup sheet\" again in a minute." }
        return "Couldn't read your KL Master Config (Google said \(code)). KL Travel keeps working as it is."
    }
}

// MARK: Backup (same file format as Android, so a backup moves between the two apps)

public enum PrefValue: Hashable, Sendable {
    case s(String), i(Int), l(Int64), b(Bool)
}

public enum Backup {
    public static let FORMAT = 1
    static let KEYS: Set<String> = ["mapsKey", "loungePrograms", "loungeNotes", "statusAlliance", "flightProvider", "flightKey", "flightCap",
        "alertsEnabled", "leaveBuffer", "airportBuffer", "alertLead", "defaultMode", "useMyLocation",
        "trips_v1", "activeTrip", "sharedTrips", "shareName", "sharedCheckMin", "myVehicle", "liveTraffic", "fxDefaultTo",
        "cardFields", "cardShowCost", "gu_routes_cap", "gu_places_cap", "gu_maps_cap"]
    public static let PLANNER_PREFIX = "planner_"
    static let PREFIXES = ["mode_", "sharedFrom_", PLANNER_PREFIX, Checklist.PREFIX, Split.PREFIX]
    public static func wanted(_ k: String) -> Bool { KEYS.contains(k) || PREFIXES.contains { k.hasPrefix($0) } }

    public struct Parsed { public let prefs: [String: PrefValue], expenses: [ExpenseEntity] }

    public static func encode(_ all: [String: PrefValue], _ expenses: [ExpenseEntity], appVersion: String) -> String {
        var p: [String: Any] = [:]
        for (k, v) in all where wanted(k) {
            switch v {
            case .s(let x): p[k] = ["t": "s", "v": x]
            case .i(let x): p[k] = ["t": "i", "v": x]
            case .l(let x): p[k] = ["t": "l", "v": x]
            case .b(let x): p[k] = ["t": "b", "v": x]
            }
        }
        let ex: [[String: Any]] = expenses.map { ["date": $0.date, "category": $0.category, "amount": $0.amount, "note": $0.note, "tripId": $0.tripId,
                                                  "currency": $0.currency, "originalAmount": $0.originalAmount, "paidBy": $0.paidBy] }
        let root: [String: Any] = ["app": "KLTravel", "format": FORMAT, "appVersion": appVersion, "prefs": p, "expenses": ex]
        return String(data: try! JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!
    }

    public static func decode(_ text: String) throws -> Parsed {
        let bad = KLError("That file isn't a KL Travel backup.")
        guard let root = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { throw bad }
        guard root["app"] as? String == "KLTravel" else { throw bad }
        let fmt = (root["format"] as? NSNumber)?.intValue ?? 0
        guard (1...FORMAT).contains(fmt) else { throw KLError("This backup is from a newer version of the app. Update the app first.") }
        var prefs: [String: PrefValue] = [:]
        for (k, ev) in root["prefs"] as? [String: Any] ?? [:] where wanted(k) {
            guard let e = ev as? [String: Any], let t = e["t"] as? String else { continue }
            switch t {
            case "s": if let v = e["v"] as? String { prefs[k] = .s(v) }
            case "i": if let v = e["v"] as? NSNumber { prefs[k] = .i(v.intValue) }
            case "l": if let v = e["v"] as? NSNumber { prefs[k] = .l(v.int64Value) }
            case "b": if let v = e["v"] as? NSNumber { prefs[k] = .b(v.boolValue) }
            default: continue
            }
        }
        var ex: [ExpenseEntity] = []
        for o in root["expenses"] as? [[String: Any]] ?? [] {
            guard let date = o["date"] as? String, let amount = (o["amount"] as? NSNumber)?.doubleValue else { throw bad }
            ex.append(ExpenseEntity(date: date, category: o["category"] as? String ?? "", amount: amount, note: o["note"] as? String ?? "",
                                    tripId: (o["tripId"] as? NSNumber)?.int64Value ?? 1, currency: (o["currency"] as? String ?? "USD").ifBlank("USD"),
                                    originalAmount: (o["originalAmount"] as? NSNumber)?.doubleValue ?? 0, paidBy: o["paidBy"] as? String ?? ""))
        }
        return Parsed(prefs: prefs, expenses: ex)
    }
}

// MARK: NetRetry (URLSession errors in place of java.net exceptions)

public enum NetRetry {
    public static let WAITS_NS: [UInt64] = [2_000_000_000, 5_000_000_000]
    nonisolated(unsafe) public static var sleep: @Sendable (UInt64) async -> Void = { try? await Task.sleep(nanoseconds: $0) }

    static func code(_ e: Error) -> URLError.Code? { (e as? URLError)?.code }
    public static func neverConnected(_ e: Error) -> Bool {
        guard let c = code(e) else { return false }
        return [.cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .notConnectedToInternet].contains(c)
    }
    public static func isBlip(_ e: Error) -> Bool {
        if let c = code(e) {
            return neverConnected(e) || [.timedOut, .networkConnectionLost, .secureConnectionFailed, .dataNotAllowed, .internationalRoamingOff].contains(c)
        }
        let m = "\(e)".lowercased()
        return m.contains("lost folder connection") || m.contains("connection reset") || m.contains("connection dropped") || m.contains("timed out")
    }
    public static func run<T>(_ what: String, retryIf: (Error) -> Bool = isBlip, _ block: () async throws -> T) async throws -> T {
        var last: Error? = nil
        for attempt in 0...WAITS_NS.count {
            if attempt > 0 { await sleep(WAITS_NS[attempt - 1]) }
            do { return try await block() } catch {
                if !retryIf(error) { throw error }
                last = error
            }
        }
        throw last!
    }
    public static func explain(_ e: Error, host: String) -> String {
        let c = code(e)
        if c == .cannotFindHost || c == .dnsLookupFailed || c == .notConnectedToInternet {
            return "Couldn't reach \(host) -- your phone had no working internet just then (tried 3 times). Check Wi-Fi or mobile data, " +
                "turn off any VPN, ad blocker or Private DNS that might block it, then try again."
        }
        if c == .timedOut || "\(e)".lowercased().contains("timed out") {
            return "\(host) took too long to answer (tried 3 times). Try again on a stronger connection, or add a keyword " +
                "(like the confirmation number) so fewer emails are read."
        }
        if c == .cannotConnectToHost { return "Couldn't connect to \(host) (tried 3 times). Check your internet and try again." }
        return "The connection to \(host) dropped (tried 3 times). Check your internet and try again."
    }
}
