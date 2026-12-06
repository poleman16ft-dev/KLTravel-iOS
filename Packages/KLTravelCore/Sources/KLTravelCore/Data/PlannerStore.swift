import Foundation

// Port of planner/data/Store.kt. Secrets (API keys, mail passwords, tokens) go in a SecretStore (the Keychain on iPhone).

public protocol SecretStore: AnyObject, Sendable {
    func get(_ key: String) -> String?
    func set(_ key: String, _ value: String?)
}
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private var m: [String: String] = [:]; private let lock = NSLock()
    public init() {}
    public func get(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return m[key] }
    public func set(_ key: String, _ value: String?) { lock.lock(); m[key] = value; lock.unlock() }
}

public struct PlannerTrip: Hashable, Sendable, Identifiable {
    public let name: String, sheetId: String, url: String, startDate: String, endDate: String
    public var id: String { sheetId }
    public init(name: String, sheetId: String, url: String, startDate: String = "", endDate: String = "") { self.name = name; self.sheetId = sheetId; self.url = url; self.startDate = startDate; self.endDate = endDate }
}

public final class PlannerStore: @unchecked Sendable {
    let plain: Prefs, secure: SecretStore, travel: Prefs
    /// [plain] and [travel] can be the same Prefs; the planner's own keys don't collide with Travel's.
    public init(plain: Prefs, secure: SecretStore, travel: Prefs) { self.plain = plain; self.secure = secure; self.travel = travel }

    public var googleAccountEmail: String { get { plain.getStr("googleAccountEmail") ?? "" } set { plain.putStr("googleAccountEmail", newValue.trimmed) } }
    public var googleLastConnectedAt: Int64 { get { plain.getLong("googleLastConnectedAt") } set { plain.putLong("googleLastConnectedAt", newValue) } }
    public var googlePlacesProjectId: String { get { plain.getStr("googlePlacesProjectId") ?? "" } set { plain.putStr("googlePlacesProjectId", newValue.trimmed) } }
    public func ensurePlacesProjectId() -> String {
        if googlePlacesProjectId.isNotBlank { return googlePlacesProjectId }
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        let id = "kl-planner-" + String((0..<8).map { _ in chars.randomElement()! })
        googlePlacesProjectId = id; return id
    }
    public var placesKey: String { get { secure.get("placesKey") ?? "" } set { secure.set("placesKey", newValue.trimmed) } }
    public var travelMapsKey: String { travel.mapsKey.trimmed }
    public func placesKeyToUse() -> String { placesKey.ifBlank(travelMapsKey) }
    public var flightKey: String { get { (secure.get("flightKey") ?? "").ifBlank(travel.flightKey) } set { secure.set("flightKey", newValue.trimmed) } }
    public var claudeKey: String { get { secure.get("claudeKey") ?? "" } set { secure.set("claudeKey", newValue.trimmed) } }
    public var searchDays: Int { get { plain.int("searchDays", 120) } set { plain.putInt("searchDays", newValue) } }
    public var searchMax: Int { get { plain.int("searchMax", 60) } set { plain.putInt("searchMax", newValue) } }
    public var claudeModel: String { get { plain.getStr("claudeModel") ?? "claude-sonnet-5" } set { plain.putStr("claudeModel", newValue.trimmed.ifEmpty("claude-sonnet-5")) } }
    public var placesKeyVerified: Bool { get { plain.bool("placesKeyVerified", false) } set { plain.putBool("placesKeyVerified", newValue) } }
    public var flightKeyVerified: Bool { get { plain.bool("flightKeyVerified", false) } set { plain.putBool("flightKeyVerified", newValue) } }
    public var claudeKeyVerified: Bool { get { plain.bool("claudeKeyVerified", false) } set { plain.putBool("claudeKeyVerified", newValue) } }

    func dates() -> J { J.parse(plain.getStr("tripDates") ?? "{}") }
    public func trips() -> [PlannerTrip] {
        let d = dates()
        return travel.trips().compactMap { t in
            guard let id = Links.sheetId(t.sheetUrl) else { return nil }
            return PlannerTrip(name: t.name, sheetId: id, url: t.sheetUrl, startDate: d[id][0].string, endDate: d[id][1].string)
        }
    }
    public func saveTrips(_ trips: [PlannerTrip]) {
        var d: [String: [String]] = [:]
        for t in trips where t.startDate.isNotBlank || t.endDate.isNotBlank { d[t.sheetId] = [t.startDate, t.endDate] }
        plain.putStr("tripDates", String(data: try! JSONSerialization.data(withJSONObject: d, options: .sortedKeys), encoding: .utf8)!)
    }
    public func addTravelTrip(_ name: String, _ url: String) { travel.activeTripId = travel.addTrip(name, url).id }
    public func removeTravelTrip(_ sheetId: String) { if let t = travel.trips().first(where: { Links.sheetId($0.sheetUrl) == sheetId }) { travel.deleteTrip(t.id) } }
    public var activeTripId: String {
        get { travel.activeTrip().flatMap { Links.sheetId($0.sheetUrl) } ?? "" }
        set { if let t = travel.trips().first(where: { Links.sheetId($0.sheetUrl) == newValue }) { travel.activeTripId = t.id } }
    }

    public func accounts() -> [EmailAccount] {
        guard let s = secure.get("accounts"), let d = s.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([EmailAccount].self, from: d)) ?? []
    }
    public func saveAccounts(_ list: [EmailAccount]) {
        secure.set("accounts", String(data: try! JSONEncoder().encode(list), encoding: .utf8))
    }

    public func exportBackup() -> [String: PrefValue] {
        ["planner_tripDates": .s(plain.getStr("tripDates") ?? "{}"), "planner_googlePlacesProjectId": .s(googlePlacesProjectId), "planner_claudeModel": .s(claudeModel),
         "planner_placesKey": .s(placesKey), "planner_claudeKey": .s(claudeKey), "planner_searchDays": .i(searchDays), "planner_searchMax": .i(searchMax)]
    }
    public func importBackup(_ m: [String: PrefValue]) {
        if case .s(let v)? = m["planner_tripDates"] { plain.putStr("tripDates", v) }
        if case .s(let v)? = m["planner_googlePlacesProjectId"] { googlePlacesProjectId = v }
        if case .s(let v)? = m["planner_claudeModel"] { claudeModel = v }
        if case .s(let v)? = m["planner_placesKey"] { placesKey = v }
        if case .s(let v)? = m["planner_claudeKey"] { claudeKey = v }
        if case .i(let v)? = m["planner_searchDays"] { searchDays = v }
        if case .i(let v)? = m["planner_searchMax"] { searchMax = v }
    }

    public func tripMailSearch(_ sheetId: String) -> TripMailSearch? { TripMailSearch.decode(plain.getStr("tripMail_\(sheetId)")) }
    public func setTripMailSearch(_ sheetId: String, _ s: TripMailSearch) { plain.putStr("tripMail_\(sheetId)", s.encode()) }
    public func imported() -> Set<String> { Set((plain.getStr("imported") ?? "").split(separator: "\n").map(String.init)) }
    public func markImported(_ keys: [String]) {
        var all = (plain.getStr("imported") ?? "").split(separator: "\n").map(String.init)
        for k in keys where !all.contains(k) { all.append(k) }
        plain.putStr("imported", all.suffix(3000).joined(separator: "\n"))
    }
    public func clearImported() { plain.remove("imported") }
}
