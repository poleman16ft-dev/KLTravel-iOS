import Foundation

// Port of data/Prefs.kt. Same key names as Android, so a Backup file moves between the two apps unchanged.

public protocol PrefStorage: AnyObject {
    func value(_ key: String) -> PrefValue?
    func set(_ key: String, _ v: PrefValue?)
    var keys: [String] { get }
}

public final class MemoryPrefStorage: PrefStorage, @unchecked Sendable {
    private var m: [String: PrefValue] = [:]
    private let lock = NSLock()
    public init() {}
    public func value(_ key: String) -> PrefValue? { lock.lock(); defer { lock.unlock() }; return m[key] }
    public func set(_ key: String, _ v: PrefValue?) { lock.lock(); m[key] = v; lock.unlock() }
    public var keys: [String] { lock.lock(); defer { lock.unlock() }; return Array(m.keys) }
}

/// UserDefaults suite "kltravel" (shared with the widget through an app group when one is given).
public final class DefaultsPrefStorage: PrefStorage, @unchecked Sendable {
    let d: UserDefaults
    static let TYPE_PREFIX = "__t_"
    public init(suite: String? = nil) { d = suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard }
    public func value(_ key: String) -> PrefValue? {
        guard let t = d.string(forKey: Self.TYPE_PREFIX + key) else { return nil }
        switch t {
        case "s": return d.string(forKey: key).map { .s($0) }
        case "i": return .i(d.integer(forKey: key))
        case "l": return .l((d.object(forKey: key) as? NSNumber)?.int64Value ?? 0)
        case "b": return .b(d.bool(forKey: key))
        default: return nil
        }
    }
    public func set(_ key: String, _ v: PrefValue?) {
        switch v {
        case nil: d.removeObject(forKey: key); d.removeObject(forKey: Self.TYPE_PREFIX + key)
        case .s(let x): d.set(x, forKey: key); d.set("s", forKey: Self.TYPE_PREFIX + key)
        case .i(let x): d.set(x, forKey: key); d.set("i", forKey: Self.TYPE_PREFIX + key)
        case .l(let x): d.set(NSNumber(value: x), forKey: key); d.set("l", forKey: Self.TYPE_PREFIX + key)
        case .b(let x): d.set(x, forKey: key); d.set("b", forKey: Self.TYPE_PREFIX + key)
        }
    }
    public var keys: [String] {
        d.dictionaryRepresentation().keys.filter { $0.hasPrefix(Self.TYPE_PREFIX) }.map { String($0.dropFirst(Self.TYPE_PREFIX.count)) }
    }
}

public final class Prefs: KeyValueStore, @unchecked Sendable {
    public let sp: PrefStorage
    public init(_ storage: PrefStorage) { sp = storage }

    // raw access
    public func str(_ k: String) -> String? { if case .s(let v)? = sp.value(k) { return v }; return nil }
    public func int(_ k: String, _ def: Int) -> Int { if case .i(let v)? = sp.value(k) { return v }; return def }
    public func long(_ k: String, _ def: Int64 = 0) -> Int64 {
        switch sp.value(k) { case .l(let v)?: return v; case .i(let v)?: return Int64(v); default: return def }
    }
    public func bool(_ k: String, _ def: Bool) -> Bool { if case .b(let v)? = sp.value(k) { return v }; return def }
    public func has(_ k: String) -> Bool { sp.value(k) != nil }
    public func remove(_ k: String) { sp.set(k, nil) }

    // KeyValueStore
    public func getStr(_ k: String) -> String? { str(k) }
    public func putStr(_ k: String, _ v: String) { sp.set(k, .s(v)) }
    public func getInt(_ k: String, _ def: Int) -> Int { int(k, def) }
    public func putInt(_ k: String, _ v: Int) { sp.set(k, .i(v)) }
    public func getLong(_ k: String) -> Int64 { long(k) }
    public func putLong(_ k: String, _ v: Int64) { sp.set(k, .l(v)) }
    public func putBool(_ k: String, _ v: Bool) { sp.set(k, .b(v)) }

    // ---- trips ----
    public func trips() -> [Trip] {
        if let s = str("trips_v1") { return Trips.decode(s) }
        let legacy = Trips.legacy(str("sheetUrl") ?? "", long("lastSync"))
        saveTrips(legacy)
        if let first = legacy.first { putLong("activeTrip", first.id) }
        return legacy
    }
    func saveTrips(_ l: [Trip]) { putStr("trips_v1", Trips.encode(l)) }

    public var activeTripId: Int64 {
        get { let id = long("activeTrip"); let t = trips(); return t.contains { $0.id == id } ? id : (t.first?.id ?? 0) }
        set { putLong("activeTrip", newValue) }
    }
    public func activeTrip() -> Trip? { let id = activeTripId; return trips().first { $0.id == id } }
    @discardableResult public func addTrip(_ name: String, _ url: String) -> Trip {
        let list = trips()
        let t = Trip(id: Trips.nextId(list), name: Trips.cleanName(name, list), sheetUrl: url.trimmed)
        saveTrips(list + [t]); return t
    }
    public func updateTrip(_ t: Trip) { saveTrips(trips().map { $0.id == t.id ? t : $0 }) }
    public func deleteTrip(_ id: Int64) { saveTrips(trips().filter { $0.id != id }); setShared(id, false) }

    public func sharedTripIds() -> Set<Int64> {
        Set((str("sharedTrips") ?? "").split(separator: ",").compactMap { Int64($0.trimmingCharacters(in: .whitespaces)) })
    }
    public func isShared(_ id: Int64) -> Bool { sharedTripIds().contains(id) }
    public func setShared(_ id: Int64, _ on: Bool) {
        var s = sharedTripIds(); if on { s.insert(id) } else { s.remove(id) }
        putStr("sharedTrips", s.sorted().map(String.init).joined(separator: ","))
    }
    public func setTripSynced(_ id: Int64, _ at: Int64) { if var t = trips().first(where: { $0.id == id }) { t.lastSync = at; updateTrip(t) } }

    public var sheetUrl: String {
        get { activeTrip()?.sheetUrl ?? "" }
        set {
            if var t = activeTrip() { t.sheetUrl = newValue.trimmed; updateTrip(t) }
            else if newValue.isNotBlank { activeTripId = addTrip("My trip", newValue).id }
        }
    }
    public var lastSync: Int64 { activeTrip()?.lastSync ?? 0 }
    public func tripKey(_ base: String) -> String { let id = activeTripId; return id == Trips.LEGACY_ID ? base : "\(base)_t\(id)" }

    public var masterConfigId: String { get { str("masterConfigId") ?? "" } set { putStr("masterConfigId", newValue) } }
    public var masterConfigSyncedAt: Int64 { get { long("masterConfigSyncedAt") } set { putLong("masterConfigSyncedAt", newValue) } }
    public var masterConfigFingerprint: String { get { str("masterConfigFp") ?? "" } set { putStr("masterConfigFp", newValue) } }

    public var mapsKey: String { get { str("mapsKey") ?? "" } set { putStr("mapsKey", newValue.trimmed) } }
    public var myVehicle: String { get { str("myVehicle") ?? "" } set { putStr("myVehicle", newValue.trimmed) } }
    public var liveTraffic: Bool { get { bool("liveTraffic", true) } set { putBool("liveTraffic", newValue) } }
    /// "phone", "light" or "dark".
    public var themeMode: String {
        get { let v = str("themeMode") ?? "phone"; return ["phone", "light", "dark"].contains(v) ? v : "phone" }
        set { putStr("themeMode", ["phone", "light", "dark"].contains(newValue) ? newValue : "phone") }
    }
    public var showCurrency: String { get { str("showCurrency") ?? "USD" } set { putStr("showCurrency", newValue.trimmed.uppercased().take(3)) } }
    public var fxDefaultTo: String { get { str("fxDefaultTo") ?? "USD" } set { putStr("fxDefaultTo", newValue.trimmed.uppercased().take(3)) } }
    public var cardFields: String { get { str("cardFields") ?? "" } set { putStr("cardFields", newValue) } }
    public var cardShowCost: Bool { get { bool("cardShowCost", true) } set { putBool("cardShowCost", newValue) } }

    public var loungePrograms: Set<LoungeProgram> { get { LoungeProgram.decode(str("loungePrograms") ?? "") } set { putStr("loungePrograms", LoungeProgram.encode(newValue)) } }
    public var loungeNotes: String { get { str("loungeNotes") ?? "" } set { putStr("loungeNotes", newValue.trimmed) } }
    public var statusAlliance: Alliance? {
        get { str("statusAlliance").flatMap { Alliance(rawValue: $0) } }
        set { putStr("statusAlliance", newValue?.rawValue ?? "") }
    }

    public var flightProvider: String { get { str("flightProvider") ?? "aerodatabox" } set { putStr("flightProvider", newValue) } }
    public var flightKey: String { get { str("flightKey") ?? "" } set { putStr("flightKey", newValue.trimmed) } }
    public var flightMonthlyCap: Int { get { int("flightCap", flightProvider == "aviationstack" ? 90 : 150) } set { putInt("flightCap", newValue) } }
    public var flightCallsThisMonth: Int { str("flightCallsMonth") == GoogleUsage.monthString() ? int("flightCalls", 0) : 0 }
    public func countFlightCall() {
        let m = GoogleUsage.monthString()
        let n = str("flightCallsMonth") == m ? int("flightCalls", 0) : 0
        putStr("flightCallsMonth", m); putInt("flightCalls", n + 1)
    }

    public var alertsEnabled: Bool { get { bool("alertsEnabled", true) } set { putBool("alertsEnabled", newValue) } }
    public var leaveBufferMin: Int { get { int("leaveBuffer", 10) } set { putInt("leaveBuffer", newValue) } }
    public var airportBufferMin: Int { get { int("airportBuffer", 120) } set { putInt("airportBuffer", newValue) } }
    public var alertLeadMin: Int { get { int("alertLead", 20) } set { putInt("alertLead", newValue) } }
    public var defaultMode: String { get { str("defaultMode") ?? "DRIVE" } set { putStr("defaultMode", newValue) } }
    public var useMyLocation: Bool { get { bool("useMyLocation", true) } set { putBool("useMyLocation", newValue) } }

    public var isProCached: Bool { get { bool("isPro", false) } set { putBool("isPro", newValue) } }
    public var proUnlockCode: String { get { str("proUnlockCode") ?? "" } set { putStr("proUnlockCode", newValue.trimmed.uppercased()) } }
    public var setupIntroSeen: Bool { get { bool("setupIntroSeen", false) } set { putBool("setupIntroSeen", newValue) } }
    public var setupDone: Bool { get { bool("setupDone", false) } set { putBool("setupDone", newValue) } }
    public func isFreshInstall() -> Bool { !has("setupDone") && !trips().contains { $0.sheetUrl.isNotBlank } && mapsKey.isBlank && flightKey.isBlank }

    public var sharedCheckMin: Int { get { SharedCheck.normalize(int("sharedCheckMin", SharedCheck.DEFAULT_MIN)) } set { putInt("sharedCheckMin", SharedCheck.normalize(newValue)) } }
    public var shareName: String { get { str("shareName") ?? "" } set { putStr("shareName", newValue.trimmed.take(40)) } }

    public func savedMode(_ id: String) -> String? { str("mode_\(id)") }
    public func setMode(_ id: String, _ mode: String) { putStr("mode_\(id)", mode) }
    public func travellers(_ tripId: Int64) -> [String] { Split.parseNames(str(Split.key(tripId)) ?? "") }
    public func setTravellers(_ tripId: Int64, _ names: [String]) { putStr(Split.key(tripId), names.joined(separator: ", ")) }
    public func checklist(_ tripId: Int64) -> [CheckItem] { Checklist.decode(str(Checklist.key(tripId)) ?? "[]") }
    public func setChecklist(_ tripId: Int64, _ items: [CheckItem]) { putStr(Checklist.key(tripId), Checklist.encode(items)) }

    // ---- backup ----
    public func exportAll() -> [String: PrefValue] {
        var m: [String: PrefValue] = [:]; for k in sp.keys { if let v = sp.value(k) { m[k] = v } }; return m
    }
    public func importAll(_ m: [String: PrefValue]) {
        for k in sp.keys where Backup.wanted(k) { sp.set(k, nil) }
        for (k, v) in m { sp.set(k, v) }
    }

    // ---- shared trips (SharedStatus.kt) ----
    public func sharedFrom(_ tripId: Int64) -> String { str("sharedFrom_\(tripId)") ?? "" }
    public func setSharedFrom(_ tripId: Int64, _ name: String) { putStr("sharedFrom_\(tripId)", name.trimmed) }
    public func sharedSender(_ tripId: Int64) -> String { sharedFrom(tripId).ifBlank("the person who shared it") }
    public func sharedCantRead(_ tripId: Int64) -> Bool { long("sharedErr_\(tripId)") > 0 }
    /// After every sync of a shared trip: [offline] errors don't count as "can't read".
    public func recordSharedSync(_ tripId: Int64, ok: Bool, changed: Bool, offline: Bool, now: Int64) {
        if ok { putLong("sharedErr_\(tripId)", 0); if changed { putLong("sharedChanged_\(tripId)", now) } }
        else if !offline { putLong("sharedErr_\(tripId)", now) }
    }
}
