import Foundation
import Observation

// Port of ui/GroupController.kt (5.8.0): who's in the open trip's group, pinging, sending your own spot while the app is
// open, keeping your battery fresh, and the 5% send. Everything it touches is swappable for tests.

public struct LocationFix: Hashable, Sendable { public let lat: Double, lng: Double, accuracyM: Int?; public init(_ lat: Double, _ lng: Double, _ acc: Int?) { self.lat = lat; self.lng = lng; accuracyM = acc } }

@MainActor @Observable
public final class GroupController {
    let prefs: Prefs
    public var store: GroupStore
    /// Your Google email and the name to show; nil when not signed in.
    public var me: () -> (String, String)?
    public var locate: () async -> LocationFix?
    public var batteryLevel: () -> Int?
    public var sheetId: () -> String?
    public var owner: () -> String = { "the trip's owner" }
    public var allSheetIds: () -> [String]
    public var peopleWithAccess: (String) async -> [String]? = { _ in nil }
    public var now: () -> Date = { Date() }

    public private(set) var members: [GroupMember] = []
    public private(set) var sharedOnly: [String] = []
    var access: [String] = []
    public private(set) var loading = false
    public var message: String?
    public private(set) var tick = 0

    public init(prefs: Prefs, store: GroupStore, me: @escaping () -> (String, String)?, locate: @escaping () async -> LocationFix?,
                batteryLevel: @escaping () -> Int?, sheetId: @escaping () -> String?) {
        self.prefs = prefs; self.store = store; self.me = me; self.locate = locate; self.batteryLevel = batteryLevel; self.sheetId = sheetId
        self.allSheetIds = { [sheetId()].compactMap { $0 } }
    }

    public var method: GroupMethod {
        get { _ = tick; return GroupMethod.parse(prefs.getStr("groupMethod") ?? "") }
        set { prefs.putStr("groupMethod", newValue.rawValue); tick += 1 }
    }
    public var mapsLink: String {
        get { _ = tick; return prefs.getStr("groupMapsLink") ?? "" }
        set { prefs.putStr("groupMapsLink", newValue.trimmed); tick += 1 }
    }
    public var lowAlertOn: Bool { get { _ = tick; return LowAlert.isOn(prefs) } set { prefs.putLong("groupLowOff", newValue ? 0 : 1); tick += 1 } }
    public var lowAlertRepeat: LowAlert.Repeat { get { _ = tick; return LowAlert.repeatMode(prefs) } set { prefs.putStr("groupLowRepeat", newValue.rawValue); tick += 1 } }

    public func isOn(_ id: String? = nil) -> Bool { _ = tick; guard let i = id ?? sheetId() else { return false }; return LowAlert.groupOn(prefs, i) }
    public func isOnHere(_ id: String? = nil) -> Bool { _ = tick; guard let i = id ?? sheetId() else { return false }; return prefs.getLong("groupOn_\(i)") > 0 }
    func setOn(_ id: String, _ on: Bool) { prefs.putLong("groupOn_\(id)", on ? 1 : 0) }
    public var allTrips: Bool { _ = tick; return prefs.getLong("groupAllTrips") > 0 }
    public func onIds() -> [String] { var seen = Set<String>(); return allSheetIds().filter { seen.insert($0).inserted && isOn($0) } }

    public func setAllTrips(_ on: Bool) async {
        prefs.putLong("groupAllTrips", on ? 1 : 0); tick += 1
        var seen = Set<String>(); let ids = allSheetIds().filter { seen.insert($0).inserted }
        if on {
            var ok = 0; for id in ids { if await send(id, low: false) { ok += 1 } }
            if ok > 0 { message = "You're on the group map of all \(ok) of your trips." }
        } else {
            for id in ids where !isOnHere(id) { await clear(id, quiet: true) }
            message = "You're off the group maps of your other trips." + (isOnHere() ? " Still on this one." : "")
        }
    }

    public var myEmail: String? { me()?.0.trimmed.lowercased() }
    public func mine(_ list: [GroupMember]? = nil) -> GroupMember? { guard let e = myEmail else { return nil }; return (list ?? members).first { $0.key == e } }
    public func others(_ list: [GroupMember]? = nil) -> [GroupMember] { (list ?? members).filter { $0.key != myEmail } }

    func explain(_ e: Error) -> String {
        if let g = e as? GroupException, g.message == GroupException.NO_EDIT {
            return "You can't write to this trip's sheet yet. Ask \(owner()) to add \(myEmail ?? "your Google email") (Group > Add someone)."
        }
        return e.localizedDescription.ifBlank("Something went wrong.")
    }

    @discardableResult func load(_ id: String) async -> [GroupMember]? {
        do { let l = try await store.read(id); members = l; updateSharedOnly(); tick += 1; return l } catch { message = explain(error); return nil }
    }
    func updateSharedOnly() {
        let inGroup = Set(members.map { $0.key })
        sharedOnly = Array(Set(access.map { $0.trimmed.lowercased() }.filter { $0.isNotBlank && !inGroup.contains($0) && $0 != myEmail })).sorted()
    }
    func loadAccess(_ id: String) async { if let a = await peopleWithAccess(id) { access = a; updateSharedOnly(); tick += 1 } }

    public func refresh() async {
        guard let id = sheetId() else { return }
        loading = true; await load(id); await loadAccess(id); loading = false
    }

    // ---- the screen ----
    @ObservationIgnored var screenTask: Task<Void, Never>?
    var lastAutoPing = Date(timeIntervalSince1970: 0)
    public func openScreen(pollSeconds: Double = 10) {
        guard let id = sheetId() else { return }
        screenTask?.cancel()
        screenTask = Task { [weak self] in
            guard let self else { return }
            self.loading = true
            let list = await self.load(id); await self.loadAccess(id); self.loading = false
            if let list, self.now().timeIntervalSince(self.lastAutoPing) > 120 { self.lastAutoPing = self.now(); await self.pingAll(list, quiet: true) }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(pollSeconds * 1e9))
                if Task.isCancelled { break }
                await self.load(id)
            }
        }
    }
    /// The first load and ping of openScreen, without the polling (tests and pull-to-refresh).
    public func openOnce() async {
        guard let id = sheetId() else { return }
        loading = true
        let list = await load(id); await loadAccess(id); loading = false
        if let list, now().timeIntervalSince(lastAutoPing) > 120 { lastAutoPing = now(); await pingAll(list, quiet: true) }
    }
    public func closeScreen() { screenTask?.cancel(); screenTask = nil }

    public func pingEveryone() async { if let id = sheetId(), let l = await load(id) { await pingAll(l, quiet: false) } }
    func pingAll(_ list: [GroupMember], quiet: Bool) async {
        guard let id = sheetId() else { return }
        let targets = others(list).filter { $0.method == .TRIP_SHEET }
        if targets.isEmpty { if !quiet { message = "No one is sharing through the trip sheet to ping." }; return }
        guard let who = me() else { if !quiet { message = "Connect your Google account (More > Planner settings) to ping." }; return }
        var failed = 0
        for t in targets { do { try await store.ping(id, t, from: who.1, at: now()) } catch { failed += 1; if !quiet { message = explain(error) } } }
        if !quiet && failed == 0 { message = "Asked \(targets.map { $0.name }.joined(separator: ", ")) for their location." }
        tick += 1
    }
    public func ping(_ m: GroupMember) async {
        guard let id = sheetId() else { return }
        guard let who = me() else { message = "Connect your Google account (More > Planner settings) to ping."; return }
        do { try await store.ping(id, m, from: who.1, at: now()); message = "Asked \(m.name) for their location. You'll see it here when their app answers." }
        catch { message = explain(error) }
    }
    public func addPerson(_ email: String) async {
        guard let id = sheetId() else { return }
        if !email.contains("@") { message = "Enter their Google email."; return }
        do { try await store.addPerson(id, email); message = "Added \(email). Google emails them a link to the trip sheet; in KL Travel they open Group and turn on \"Show me\"." }
        catch { message = explain(error) }
    }

    // ---- your own spot ----
    public func setSharing(_ on: Bool) async {
        guard let id = sheetId() else { return }
        setOn(id, on); tick += 1
        if on { await send(id, low: false) } else { await clear(id) }
    }
    public func shareNow() async { for id in (allTrips ? onIds() : [sheetId()].compactMap { $0 }) { await send(id, low: false) } }
    public func rememberSpot() async { if isOn(), let f = await locate() { LastFix.save(prefs, f, now()) } }

    @discardableResult public func send(_ id: String, low: Bool) async -> Bool {
        guard let (email, name) = me() else { message = "Connect your Google account (More > Planner settings) to join the group."; return false }
        let m = method
        if m == .GOOGLE_MAPS && !TripGroup.isMapsLink(mapsLink) { message = "Paste your Google Maps location-sharing link first (or choose Through the trip sheet)."; return false }
        let fix = (m == .TRIP_SHEET || low) ? await locate() : nil
        if let fix { LastFix.save(prefs, fix, now()) }
        if m == .TRIP_SHEET && fix == nil { message = "Couldn't get your location. Allow location for KL Travel and try again."; return false }
        let t = now()
        let row = GroupMember(name: name, email: email, method: m, mapsLink: m == .GOOGLE_MAPS ? mapsLink : "", lat: fix?.lat, lng: fix?.lng, accuracyM: fix?.accuracyM,
                              battery: batteryLevel(), updated: t, lowBatteryAt: low ? t : nil, batteryAt: t)
        do { try await store.save(id, row); await load(id); return true } catch { message = explain(error); return false }
    }
    func clear(_ id: String, quiet: Bool = false) async {
        guard let (email, name) = me() else { return }
        do {
            try await store.save(id, GroupMember(name: name, email: email, method: method, updated: now()))
            if !quiet { message = "You're off this trip's group map. Your spot was removed." }
            if id == sheetId() { await load(id) }
        } catch { if !quiet { message = explain(error) } }
    }
    public func answerIfAsked() async {
        if me() == nil { return }
        for id in onIds() {
            guard let list = try? await store.read(id) else { continue }
            if id == sheetId() { members = list; tick += 1 }
            if TripGroup.needsAnswer(mine(list)) { await send(id, low: false) }
        }
    }

    // ---- battery ----
    var batterySentThisOpen = false
    public func appOpened() { batterySentThisOpen = false }
    func maybeSendBattery(_ level: Int) async {
        guard let email = me()?.0 else { return }
        let ids = onIds(); if ids.isEmpty { return }
        let t = now()
        let lastAt = prefs.getLong("groupBatteryAt"), lastLevel = Int(prefs.getLong("groupBatteryLevel"))
        if lastAt > 0 && t.timeIntervalSince1970 * 1000 - Double(lastAt) < Double(TripGroup.BATTERY_MIN_GAP_MIN) * 60_000 { return }
        if batterySentThisOpen && abs(level - lastLevel) < TripGroup.BATTERY_STEP { return }
        batterySentThisOpen = true
        prefs.putLong("groupBatteryAt", Int64(t.timeIntervalSince1970 * 1000)); prefs.putLong("groupBatteryLevel", Int64(level))
        var shown = false
        for id in ids { if (try? await store.saveBattery(id, email, level: level, at: t)) == true && id == sheetId() { shown = true } }
        if shown, let id = sheetId() { await load(id) }
    }
    public func onBattery(_ level: Int) async {
        if level > TripGroup.LOW_BATTERY || !LowAlert.isOn(prefs) { await maybeSendBattery(level) }
        if level > TripGroup.BATTERY_REARM { for id in allSheetIds() { LowAlert.charged(prefs, id) }; return }
        if level > TripGroup.LOW_BATTERY || !LowAlert.isOn(prefs) { return }
        let t = now()
        let ids = onIds().filter { !LowAlert.alreadySent(prefs, $0, now: t) }
        if ids.isEmpty { return }
        for id in ids { LowAlert.markSent(prefs, id, t) }
        for id in ids { await send(id, low: true) }
    }
}

public enum LastFix {
    public static func save(_ p: Prefs, _ f: LocationFix, _ at: Date) { p.putStr("groupLastFix", "\(f.lat),\(f.lng),\(f.accuracyM.map(String.init) ?? ""),\(Int64(at.timeIntervalSince1970 * 1000))") }
    public static func get(_ p: Prefs) -> (LocationFix, Date)? {
        guard let parts = p.getStr("groupLastFix")?.split(separator: ",", omittingEmptySubsequences: false), parts.count >= 4,
              let lat = Double(parts[0]), let lng = Double(parts[1]), let ms = Int64(parts[3]) else { return nil }
        return (LocationFix(lat, lng, Int(parts[2])), Date(timeIntervalSince1970: Double(ms) / 1000))
    }
}

public enum LowAlert {
    public enum Repeat: String, CaseIterable, Sendable {
        case AFTER_CHARGE, ONCE_A_DAY
        public var label: String { self == .AFTER_CHARGE ? "Again after charging past 10%" : "At most once a day" }
    }
    public static func groupOn(_ p: Prefs, _ sheetId: String) -> Bool { p.getLong("groupAllTrips") > 0 || p.getLong("groupOn_\(sheetId)") > 0 }
    static func key(_ id: String) -> String { "groupLowSent_\(id)" }
    public static func isOn(_ p: Prefs) -> Bool { p.getLong("groupLowOff") <= 0 }
    public static func repeatMode(_ p: Prefs) -> Repeat { Repeat(rawValue: p.getStr("groupLowRepeat") ?? "") ?? .AFTER_CHARGE }
    public static func alreadySent(_ p: Prefs, _ id: String, now: Date, zone: TimeZone = .current) -> Bool {
        let at = p.getLong(key(id))
        if at <= 0 { return false }
        switch repeatMode(p) {
        case .AFTER_CHARGE: return true
        case .ONCE_A_DAY: return at > 1 && LocalDateTime.from(Date(timeIntervalSince1970: Double(at) / 1000), zone).date == LocalDateTime.from(now, zone).date
        }
    }
    public static func markSent(_ p: Prefs, _ id: String, _ now: Date) { p.putLong(key(id), Int64(now.timeIntervalSince1970 * 1000)) }
    public static func charged(_ p: Prefs, _ id: String) { if repeatMode(p) == .AFTER_CHARGE { p.putLong(key(id), 0) } }

    /// The background check (iOS background refresh). Returns what it did.
    public static func lowBatteryInBackground(_ p: Prefs, _ store: GroupStore, _ sheetId: String, me: (String, String)?, level: Int?, now: Date = Date()) async throws -> String {
        guard let level else { return "no battery level" }
        if level > TripGroup.BATTERY_REARM { charged(p, sheetId); return "battery ok" }
        if level > TripGroup.LOW_BATTERY { return "battery ok" }
        if !isOn(p) { return "5% alert off" }
        if !groupOn(p, sheetId) { return "not on the group map" }
        if alreadySent(p, sheetId, now: now) { return "already sent" }
        guard let (email, name) = me else { return "not signed in" }
        let method = GroupMethod.parse(p.getStr("groupMethod") ?? "")
        let spot = LastFix.get(p)
        try await store.save(sheetId, GroupMember(name: name, email: email, method: method, mapsLink: method == .GOOGLE_MAPS ? p.getStr("groupMapsLink") ?? "" : "",
                                                  lat: spot?.0.lat, lng: spot?.0.lng, accuracyM: spot?.0.accuracyM, battery: level, updated: spot?.1, lowBatteryAt: now, batteryAt: now))
        markSent(p, sheetId, now)
        return spot != nil ? "sent last spot" : "sent without a spot"
    }
}
