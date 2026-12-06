import Foundation
import Observation

// Port of ui/TravelViewModel.kt plus work/FlightUpdater.kt, net/CheckoutTravel.kt (refresh/build) and OriginResolver.resolve.
// Phone-specific things (location, battery, notifications, widget, OCR, Google account) come in through TravelPlatform.

public protocol TravelPlatform: AnyObject {
    func currentLocation() async -> LocationFix?
    func batteryLevel() -> Int?
    func notify(id: String, title: String, body: String, itemId: String?)
    func refreshWidget()
    func recognizeText(_ image: URL) async -> String
    /// Signed-in Google account (email, display name), or nil.
    func googleAccount() -> (String, String)?
    func googleAccessToken() async throws -> String
    var appVersion: String { get }
}

public struct RouteState: Sendable, Equatable {
    public var loading = false, route: RouteResult? = nil, error: String? = nil, originLabel: String? = nil, leaveBy: LocalDateTime? = nil
    public init(loading: Bool = false, route: RouteResult? = nil, error: String? = nil, originLabel: String? = nil, leaveBy: LocalDateTime? = nil) {
        self.loading = loading; self.route = route; self.error = error; self.originLabel = originLabel; self.leaveBy = leaveBy
    }
}
public struct FlightUi: Sendable, Equatable { public var loading = false, text: String? = nil, error: String? = nil, checkedAt: Int64 = 0 }

public enum FlightUpdater {
    public static func cached(_ p: Prefs, _ id: String) -> String? { p.getStr("fcache_\(id)") }
    public static func plane(_ p: Prefs, _ id: String) -> String? { p.getStr("fplane_\(id)").flatMap { $0.isBlank ? nil : $0 } }
    public static func cachedAt(_ p: Prefs, _ id: String) -> Int64 { p.getLong("flast_\(id)") }
    public static func refresh(_ p: Prefs, _ item: TripItem, notify: ((String, String) -> Void)?, http: Transport = URLSessionTransport.shared) async throws -> FlightStatus? {
        let st = try await FlightClient.fetch(p, item.flight, item.date, http: http)
        p.putLong("flast_\(item.id)", SheetRepository.nowMs())
        guard let st else { p.putStr("fcache_\(item.id)", "No live data yet for \(item.flight)\n"); return nil }
        p.putStr("fcache_\(item.id)", st.headline() + "\n" + st.detailLine())
        if let a = st.aircraft { p.putStr("fplane_\(item.id)", a) }
        let sig = st.signature(), old = p.getStr("fsig_\(item.id)")
        if let notify, old != sig, old != nil || st.isCancelled || st.isDelayed {
            let title = st.isCancelled ? "\(item.flight) cancelled" : st.isDelayed ? "\(item.flight) delayed" : "\(item.flight) update"
            notify(title, [st.headline(), st.detailLine()].filter { $0.isNotBlank }.joined(separator: "\n"))
        }
        p.putStr("fsig_\(item.id)", sig)
        return st
    }
}

public extension CheckoutTravel {
    static func mode(_ p: Prefs, _ flight: TripItem) -> TravelMode { TravelMode.from(p.savedMode(flight.id) ?? TravelMode.hint(flight.transport)?.rawValue ?? p.defaultMode) }
    static func lookup(_ p: Prefs) -> (TripItem, TripItem) -> TripBuilder.Travel? {
        { out, flight in
            let m = mode(p, flight)
            let s = p.getLong(key(out, flight, m))
            return s > 0 ? TripBuilder.Travel(seconds: Int(s), mode: m.label) : nil
        }
    }
    static func build(_ p: Prefs, _ events: [EventEntity], _ hotels: [HotelEntity]) -> [TripItem] {
        TripBuilder.build(events, hotels, airportBufferMin: p.airportBufferMin, travel: lookup(p))
    }
    /// Looks up missing hotel-to-airport times. True when one was saved.
    static func refresh(_ env: AppEnv, _ events: [EventEntity], _ hotels: [HotelEntity]) async -> Bool {
        if env.mapsKey == nil { return false }
        var changed = false
        for (out, flight) in TripBuilder.checkoutFlightPairs(TripBuilder.build(events, hotels, adjustCheckouts: false)) {
            if out.address.isBlank || flight.address.isBlank { continue }
            let m = mode(env.prefs, flight), k = key(out, flight, m)
            if env.prefs.getLong(k) > 0 { continue }
            guard let r = try? await RoutesClient.compute(env, .address(out.address), .address(flight.address), m, eventStart: flight.start) else { continue }
            if r.durationSec > 0 { env.prefs.putLong(k, r.durationSec); changed = true }
        }
        return changed
    }
}

@MainActor @Observable
public final class TravelModel {
    public let env: AppEnv
    public var prefs: Prefs { env.prefs }
    public var store: TravelStore { env.store }
    public weak var platform: TravelPlatform?
    public let repo: SheetRepository
    public let group: GroupController

    // ---- trip data ----
    public private(set) var tripId: Int64
    public private(set) var items: [TripItem] = []
    public private(set) var hotels: [HotelEntity] = []
    public private(set) var events: [EventEntity] = []
    public private(set) var expenses: [ExpenseEntity] = []
    public private(set) var trips: [Trip] = []
    public private(set) var activeTrip: Trip?
    public private(set) var spans: [Int64: TripSpan] = [:]
    public var tripError: String?
    public var showSetup: Bool
    public var showTrips: Bool
    public var showGuide = false
    public var syncMessage: String?
    public private(set) var syncing = false
    public private(set) var lastSync: Int64
    public private(set) var sharedTick = 0
    public private(set) var shareCount = 0
    public var openGroup = false
    public private(set) var restoreTick = 0
    public private(set) var isPro: Bool

    public init(env: AppEnv) {
        self.env = env
        repo = SheetRepository(store: env.store, prefs: env.prefs, http: env.http)
        tripId = env.prefs.activeTripId
        showSetup = env.prefs.isFreshInstall()
        showTrips = env.prefs.activeTrip() == nil
        lastSync = env.prefs.lastSync
        isPro = env.prefs.isProCached
        showCurrency = env.prefs.showCurrency
        fxFrom = env.prefs.getStr("fx_pair_from") ?? "USD"
        fxTo = env.prefs.getStr("fx_pair_to") ?? env.prefs.fxDefaultTo
        fxDefaultTo = env.prefs.fxDefaultTo
        useMyLocation = env.prefs.useMyLocation
        let prefs = env.prefs
        group = GroupController(prefs: prefs, store: SheetsGroupStore(client: { nil }, publicTab: { _, _ in nil }), me: { nil }, locate: { nil }, batteryLevel: { nil }, sheetId: { nil })
        weather = loadCachedWeather()
        reload()
        refreshTrips()
        wireGroup()
    }

    /// Connects the group controller to this model (after init so it can capture self).
    func wireGroup() {
        let repo = self.repo
        group.store = SheetsGroupStore(client: { [weak self] in self?.sheetClient() }, publicTab: { id, tab in await repo.publicTab(id, tab) })
        group.me = { [weak self] in
            guard let self, let (email, name) = self.platform?.googleAccount() else { return nil }
            return (email, self.prefs.shareName.ifBlank(name).ifBlank(email.substringBefore("@")))
        }
        group.locate = { [weak self] in await self?.platform?.currentLocation() }
        group.batteryLevel = { [weak self] in self?.platform?.batteryLevel() }
        group.sheetId = { [weak self] in SheetLinks.extractSheetId(self?.activeTrip?.sheetUrl ?? "") }
        group.owner = { [weak self] in
            guard let self, let id = self.activeTrip?.id, self.prefs.isShared(id) else { return "the trip's owner" }
            return self.prefs.sharedSender(id)
        }
        group.peopleWithAccess = { [weak self] id in try? await self?.sheetClient()?.sharedWithEmails(id) }
        group.allSheetIds = { [weak self] in
            guard let self else { return [] }
            var seen = Set<String>()
            return ([SheetLinks.extractSheetId(self.activeTrip?.sheetUrl ?? "")].compactMap { $0 } + self.prefs.trips().compactMap { SheetLinks.extractSheetId($0.sheetUrl) })
                .filter { seen.insert($0).inserted }
        }
    }

    /// The signed-in Google account's Sheets/Drive client, or nil.
    public func sheetClient() -> SheetClient? {
        guard platform?.googleAccount() != nil else { return nil }
        let c = SheetClient(env.http) { [weak self] in
            guard let p = self?.platform else { throw OAuthException(message: "Sign in with Google first.") }
            return try await p.googleAccessToken()
        }
        c.log = { DebugLog.log($0) }
        return c
    }

    /// Re-reads the open trip from storage and rebuilds the timeline.
    public func reload() {
        events = store.events(tripId); hotels = store.hotels(tripId); expenses = store.expenses(tripId)
        items = CheckoutTravel.build(prefs, events, hotels)
        let e = events, h = hotels
        Task { [weak self] in
            guard let self else { return }
            if await CheckoutTravel.refresh(self.env, e, h) { self.items = CheckoutTravel.build(self.prefs, self.events, self.hotels) }
            await self.loadFx(self.costs())
        }
    }

    // ---- currencies ----
    public private(set) var showCurrency: String
    public private(set) var fx: [String: Double] = [:]
    var fxFetching = Set<String>()
    func fxKey(_ from: String, _ to: String, _ paid: String) -> String { "\(from)>\(to)" + (paid.isNotBlank ? "@\(paid)" : "") }
    public func rate(_ currency: String, _ to: String, _ paid: String) -> Double? {
        let from = currency.ifBlank(showCurrency)
        return from == to ? 1 : fx[fxKey(from, to, paid)]
    }
    public func costText(_ amount: Double, _ currency: String, _ paid: String) -> String { Money.display(amount, currency, showCurrency, rate(currency, showCurrency, paid)) }
    public func usdText(_ amount: Double) -> String { Money.display(amount, "USD", showCurrency, rate("USD", showCurrency, "")) }
    public func costInUsd(_ amount: Double, _ currency: String, _ paid: String) -> Double? { rate(currency, "USD", paid).map { amount * $0 } }
    public func setFxForTest(_ r: [String: Double]) { fx = r }
    public func changeShowCurrency(_ code: String) {
        let c = Money.code(code)
        if !Money.isCode(c) || c == showCurrency { return }
        prefs.showCurrency = c; showCurrency = c
        Task { await loadFx(costs()) }
    }
    func costs() -> [(Double, String, String)] { events.compactMap { e in e.cost.map { ($0, e.currency, e.paid) } } + hotels.compactMap { h in h.cost.map { ($0, h.currency, h.paid) } } }
    public func loadFx(_ costs: [(Double, String, String)]) async {
        let targets = Set([showCurrency, "USD"])
        var pairs: [(String, String)] = [], seen = Set<String>()
        for (amt, cur, paid) in costs where amt > 0 { let f = cur.ifBlank(showCurrency); if seen.insert("\(f)|\(paid)").inserted { pairs.append((f, paid)) } }
        if seen.insert("USD|").inserted { pairs.append(("USD", "")) }
        for (from, paid) in pairs { for to in targets where to != from {
            let key = fxKey(from, to, paid)
            if fx[key] != nil || !fxFetching.insert(key).inserted { continue }
            let r = paid.isBlank ? try? await CurrencyClient.rate(prefs, from, to, http: env.http) : try? await CurrencyClient.rateOn(prefs, from, to, paid, http: env.http)
            if let r { fx[key] = r.rate }
            fxFetching.remove(key)
        } }
    }
    public var plannedTotal: Double {
        var t = 0.0
        for e in events { if let c = e.cost, let u = costInUsd(c, e.currency, e.paid) { t += u } }
        for h in hotels { if let c = h.cost, let u = costInUsd(c, h.currency, h.paid) { t += u } }
        return t
    }
    public var plannedByCategory: [(String, Double)] { Budget.plannedByCategory(events, hotels) { [self] a, c, p in costInUsd(a, c, p) } }

    // ---- travellers ----
    public var travellers: [String] { _ = restoreTick; return prefs.travellers(tripId) }
    public func saveTravellers(_ names: [String]) { prefs.setTravellers(tripId, names); restoreTick += 1 }

    // ---- trips ----
    public func finishSetup() { prefs.setupDone = true; showSetup = false; showTrips = prefs.activeTrip() == nil }
    public func startSetup() { showSetup = true }
    public func refreshTrips() {
        trips = prefs.trips(); activeTrip = prefs.activeTrip()
        var s: [Int64: TripSpan] = [:]; for t in trips { s[t.id] = store.span(t.id) }; spans = s
    }
    public func openTrips() { tripError = nil; refreshTrips(); showTrips = true }
    public func selectTrip(_ id: Int64) {
        guard prefs.trips().contains(where: { $0.id == id }) else { return }
        prefs.activeTripId = id; tripId = id
        selectedId = nil; routeTask?.cancel(); routeState = RouteState(); flight = FlightUi()
        lastSync = prefs.lastSync; weather = loadCachedWeather(); weatherError = nil
        lastAutoSync = 0; showTrips = false; tripError = nil
        refreshTrips(); reload(); syncOnOpen(); platform?.refreshWidget()
        Task { await refreshShareCount() }
    }
    func linkProblem(_ link: String) -> String? { link.isNotBlank && SheetLinks.extractSheetId(link) == nil ? "That doesn't look like a Google Sheets link." : nil }
    @discardableResult public func addTrip(_ name: String, _ link: String) -> Bool {
        if let p = linkProblem(link.trimmed) { tripError = p; return false }
        selectTrip(prefs.addTrip(name, link).id); return true
    }
    public func renameTrip(_ id: Int64, _ name: String) {
        if var t = prefs.trips().first(where: { $0.id == id }) { t.name = Trips.cleanName(name, prefs.trips().filter { $0.id != id }); prefs.updateTrip(t) }
        refreshTrips()
    }
    @discardableResult public func setTripLink(_ id: Int64, _ link: String) -> Bool {
        if let p = linkProblem(link.trimmed) { tripError = p; return false }
        if var t = prefs.trips().first(where: { $0.id == id }) { t.sheetUrl = link.trimmed; prefs.updateTrip(t) }
        tripError = nil; refreshTrips()
        if id == prefs.activeTripId { sync() }
        return true
    }
    public func deleteTrip(_ id: Int64) {
        let wasActive = id == prefs.activeTripId
        prefs.deleteTrip(id)
        try? FileManager.default.removeItem(at: env.dir("confirm_shots").appendingPathComponent(String(id)))
        store.deleteTrip(id)
        if wasActive {
            prefs.activeTripId = prefs.trips().first?.id ?? 0; tripId = prefs.activeTripId
            selectedId = nil; routeState = RouteState(); flight = FlightUi(); lastSync = prefs.lastSync; weather = loadCachedWeather()
            reload()
        }
        refreshTrips()
    }

    // ---- setup link ----
    public var pendingSetup: SetupLink.Parsed?
    @discardableResult public func receiveSetup(_ text: String?) -> Bool {
        guard let p = text.flatMap(SetupLink.parse), !p.isEmpty else {
            syncMessage = "No KL Travel setup link found. Copy Claude's whole message (or the kltravel://setup link) and try again."; return false
        }
        pendingSetup = p; return true
    }
    public func applySetup() {
        guard let p = pendingSetup else { return }
        pendingSetup = nil
        if let k = p.mapsKey { prefs.mapsKey = k }
        if let k = p.flightKey { prefs.flightProvider = p.flightProvider ?? "aerodatabox"; prefs.flightKey = k }
        if let c = p.currency { prefs.fxDefaultTo = c }
        if !p.lounges.isEmpty { prefs.loungePrograms = prefs.loungePrograms.union(p.lounges) }
        if let url = p.sheetUrl { if let e = existingFor(url) { selectTrip(e.id) } else { addTrip(p.tripName ?? "My trip", url) } }
        prefs.setupDone = true; prefs.setupIntroSeen = true; showSetup = false; showGuide = false
        showTrips = prefs.activeTrip() == nil
        var parts: [String] = []
        if p.mapsKey != nil { parts.append("Maps key") }
        if p.flightKey != nil { parts.append("flight updates") }
        if let c = p.currency { parts.append("currency \(c)") }
        if !p.lounges.isEmpty { parts.append("\(p.lounges.count) lounge \(p.lounges.count == 1 ? "membership" : "memberships")") }
        if p.sheetUrl != nil { parts.append("trip \(p.tripName ?? "My trip")") }
        syncMessage = "Set up from Claude: " + parts.joined(separator: ", ") + "."
    }

    // ---- sharing ----
    public var pendingShare: TripShare.Parsed?
    public var pendingShareExisting: Trip? { pendingShare.flatMap { existingFor($0.sheetUrl) } }
    func existingFor(_ url: String) -> Trip? {
        guard let sid = SheetLinks.extractSheetId(url) else { return nil }
        return prefs.trips().first { SheetLinks.extractSheetId($0.sheetUrl) == sid }
    }
    public func sharedTripText(from: String? = nil) -> String {
        var modes: [String: String] = [:]; for i in items { if let m = prefs.savedMode(i.id) { modes[i.id] = m } }
        return TripShare.encode(name: activeTrip?.name ?? "", sheetUrl: activeTrip?.sheetUrl ?? "", events: store.events(tripId), hotels: store.hotels(tripId),
                                appVersion: platform?.appVersion ?? "", from: from ?? prefs.shareName, modes: modes)
    }
    public var shareDialog = false
    public private(set) var shareState: LinkAccess.State?
    public private(set) var shareSignedIn = false
    public private(set) var shareFixing = false
    public private(set) var shareError: String?
    public var shareWeb = false
    public var linkRead: (String) async -> Bool? = { _ in nil }
    public func openShareDialog(web: Bool = false) { shareWeb = web; shareDialog = true; shareError = nil; Task { await checkShare() } }
    public func webLink(from: String) -> String? { WebLink.url(SheetLinks.extractSheetId(activeTrip?.sheetUrl ?? ""), activeTrip?.name ?? "", from: from) }
    func linkDrive() -> LinkAccess.Drive? {
        guard let c = sheetClient() else { return nil }
        return LinkAccess.Drive(isShared: { try await c.isSharedByLink($0) }, share: { try await c.shareByLink($0) })
    }
    public func checkShare() async {
        shareState = nil
        let drive = linkDrive(); shareSignedIn = drive != nil
        let http = env.http
        shareState = await LinkAccess.check(SheetLinks.extractSheetId(activeTrip?.sheetUrl ?? ""), drive: drive) { [weak self] id in
            if let r = self?.linkRead, let v = await r(id) { return v }
            return await LinkAccess.publicRead(http, id)
        }
    }
    public func makeViewableByLink() async {
        guard let id = SheetLinks.extractSheetId(activeTrip?.sheetUrl ?? "") else { return }
        shareFixing = true; shareError = nil
        do { guard let d = linkDrive() else { throw KLError("Connect your Google account first (Planner settings)") }; try await d.share(id) }
        catch { shareError = "Couldn't change the sharing (\(error.localizedDescription)). Do it in Google Sheets instead (steps below)." }
        shareFixing = false
        await checkShare()
    }
    public func receiveShared(_ text: String) {
        do { pendingShare = try TripShare.decode(text) } catch { syncMessage = error.localizedDescription.ifBlank("Couldn't open that shared trip.") }
    }
    public func acceptShared() {
        guard let p = pendingShare else { return }
        pendingShare = nil
        let existing = existingFor(p.sheetUrl)
        let link = SheetLinks.extractSheetId(p.sheetUrl) != nil ? p.sheetUrl : ""
        let t = existing ?? prefs.addTrip(p.name, link)
        prefs.setShared(t.id, existing == nil || prefs.isShared(t.id))
        if prefs.isShared(t.id) && p.from.isNotBlank { prefs.setSharedFrom(t.id, p.from) }
        for (raw, m) in p.modes { let id = Trips.scopedId(t.id, raw); if prefs.savedMode(id) == nil { prefs.setMode(id, m) } }
        store.replaceAll(t.id, events: p.events.map { var e = $0; e.tripId = t.id; e.id = Trips.scopedId(t.id, TripShare.rawId($0.id)); return e },
                         hotels: p.hotels.map { var h = $0; h.tripId = t.id; h.id = Trips.scopedId(t.id, TripShare.rawId($0.id)); return h })
        if showSetup { prefs.setupDone = true; prefs.setupIntroSeen = true; showSetup = false }
        showGuide = false
        selectTrip(t.id)
        let whose = p.from.ifBlank("theirs") == "theirs" ? "theirs" : "\(p.from)'s"
        syncMessage = "Added \(p.name): \(p.summary)." + (link.isNotBlank ? " It updates when \(whose) changes." : "")
    }

    // ---- backup ----
    public var plannerStore: PlannerStore?
    public func backupText() -> String {
        var all = prefs.exportAll(); for (k, v) in plannerStore?.exportBackup() ?? [:] { all[k] = v }
        return Backup.encode(all, store.allExpenses(), appVersion: platform?.appVersion ?? "")
    }
    public func restoreBackup(_ text: String) {
        do {
            let b = try Backup.decode(text)
            prefs.importAll(b.prefs.filter { !$0.key.hasPrefix(Backup.PLANNER_PREFIX) })
            plannerStore?.importBackup(b.prefs.filter { $0.key.hasPrefix(Backup.PLANNER_PREFIX) })
            let have = store.allExpenses()
            store.replaceExpenses(b.expenses.map { n in
                var x = n
                x.receiptPath = have.first { o in o.receiptPath.isNotBlank && o.date == n.date && o.amount == n.amount && o.note == n.note && o.tripId == n.tripId }?.receiptPath ?? ""
                return x
            })
            tripId = prefs.activeTripId; selectedId = nil; routeState = RouteState(); flight = FlightUi()
            lastSync = prefs.lastSync; weather = loadCachedWeather(); weatherError = nil; lastAutoSync = 0
            showTrips = prefs.activeTrip() == nil
            refreshTrips(); reload(); restoreTick += 1
            syncMessage = "Restored \(b.prefs.count) settings and \(b.expenses.count) expenses."
            if prefs.sheetUrl.isNotBlank { sync(silent: true) }
            platform?.refreshWidget()
        } catch { syncMessage = "Couldn't restore: \(error.localizedDescription.ifBlank("unreadable file"))" }
    }

    // ---- sync ----
    var lastAutoSync: Int64 = 0
    public var syncer: ((Int64) async -> Result<SyncResult, Error>)?
    public func syncOnOpen() {
        if prefs.sheetUrl.isBlank { return }
        let now = SheetRepository.nowMs()
        if now - lastAutoSync < 20_000 { return }
        lastAutoSync = now
        sync(silent: true)
    }
    func doSync(_ id: Int64) async -> Result<SyncResult, Error> { if let s = syncer { return await s(id) }; return await repo.sync(id) }
    public func sync(silent: Bool = false) { Task { await syncNow(silent: silent) } }
    public func syncNow(silent: Bool = false) async {
        if syncing { return }
        syncing = true
        let synced = tripId
        let r = await doSync(synced)
        if synced == tripId { lastSync = prefs.lastSync }
        let shared = prefs.isShared(synced)
        switch r {
        case .success(let s):
            if !silent { syncMessage = "Synced \(s.events) events, \(s.hotels) lodging" + (s.warnings.isEmpty ? "" : " (\(s.warnings.count) warnings: \(s.warnings[0]))") }
            else if s.changed && shared { syncMessage = updatedMessage(synced) }
        case .failure(let e):
            let offline = NetRetry.neverConnected(e) || e is NetworkException
            if !silent || (!offline && !shared) {
                syncMessage = shared && !offline
                    ? "Not getting updates: ask \(prefs.sharedSender(synced)) to share the sheet by link (\"Anyone with the link: Viewer\"). You still have everything they sent."
                    : e.localizedDescription.ifBlank("Sync failed")
            }
        }
        syncing = false; sharedTick += 1
        if synced == tripId { reload() }
        refreshTrips()
        platform?.refreshWidget()
        refreshWeather()
    }
    func updatedMessage(_ id: Int64) -> String { "\(prefs.trips().first { $0.id == id }?.name ?? "This trip") was updated by \(prefs.sharedSender(id))." }

    public struct SharedInfo: Sendable { public let from: String, lastUpdated: Int64, cantRead: Bool }
    public func sharedInfo() -> SharedInfo? {
        _ = sharedTick
        guard let t = activeTrip, prefs.isShared(t.id) else { return nil }
        return SharedInfo(from: prefs.sharedFrom(t.id), lastUpdated: t.lastSync, cantRead: prefs.sharedCantRead(t.id) || t.sheetUrl.isBlank)
    }
    public func setSharedCheck(_ min: Int) { prefs.sharedCheckMin = min; if pollTask != nil { startPolling() } }

    @ObservationIgnored var pollTask: Task<Void, Never>?
    @ObservationIgnored var groupTask: Task<Void, Never>?
    var lastSharedSync: Int64 = 0
    public var pollSeconds: Double? = nil
    public func onAppResumed() {
        group.appOpened()
        syncOnOpen(); syncSharedTrips(); startPolling(); startGroupWatch()
        Task { await refreshShareCount() }
    }
    public func onAppPaused() { pollTask?.cancel(); pollTask = nil; groupTask?.cancel(); groupTask = nil }
    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let s = self.pollSeconds ?? Double(self.prefs.sharedCheckMin * 60)
                if s <= 0 { return }
                try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
                if Task.isCancelled { return }
                if !self.prefs.sharedTripIds().isEmpty { self.syncSharedTrips(force: true) }
            }
        }
    }
    func startGroupWatch() {
        groupTask?.cancel()
        let now = SheetRepository.nowMs()
        Task { await group.answerIfAsked() }
        if let id = group.sheetId(), now - prefs.getLong("groupLastSend") > 120_000 {
            if (group.isOn(id) || group.allTrips) && group.method == .TRIP_SHEET { prefs.putLong("groupLastSend", now); Task { await group.shareNow() } }
            else if group.isOn(id) { prefs.putLong("groupLastSend", now); Task { await group.rememberSpot() } }
        }
        groupTask = Task { [weak self] in
            while !Task.isCancelled { try? await Task.sleep(nanoseconds: 30_000_000_000); if Task.isCancelled { return }; await self?.group.answerIfAsked() }
        }
    }
    public func refreshShareCount() async {
        guard let id = SheetLinks.extractSheetId(activeTrip?.sheetUrl ?? "") else { shareCount = 0; return }
        shareCount = Int(prefs.getLong("shareCount_\(id)"))
        let members = ((try? await group.store.read(id)) ?? []).map { $0.email }
        let drive = try? await sheetClient()?.sharedWithEmails(id)
        if let n = LinkAccess.count(drive, members, me: platform?.googleAccount()?.0) {
            prefs.putLong("shareCount_\(id)", Int64(n)); if id == SheetLinks.extractSheetId(activeTrip?.sheetUrl ?? "") { shareCount = n }
        }
    }
    public func refreshAll() async { await syncNow(); syncSharedTrips(force: true) }
    public func syncSharedTrips(force: Bool = false) {
        let now = SheetRepository.nowMs()
        if !force && now - lastSharedSync < 30_000 { return }
        lastSharedSync = now
        let ids = prefs.sharedTripIds().filter { id in prefs.trips().contains { $0.id == id && $0.sheetUrl.isNotBlank } }
        if ids.isEmpty { return }
        if ids.contains(tripId) && force { sync(silent: true) }
        Task {
            for id in ids where id != tripId { if case .success(let s) = await doSync(id), s.changed { syncMessage = updatedMessage(id) } }
            sharedTick += 1
        }
    }

    // ---- detail ----
    public private(set) var selectedId: String?
    public func open(_ id: String) { selectedId = id }
    public func close() { selectedId = nil; routeTask?.cancel() }
    public func flightCache(_ id: String) -> String? { FlightUpdater.cached(prefs, id) }
    public private(set) var mode: TravelMode = .DRIVE
    public private(set) var useMyLocation: Bool
    public private(set) var routeState = RouteState()
    @ObservationIgnored var routeTask: Task<Void, Never>?
    public func effectiveMode(_ item: TripItem) -> TravelMode { TravelMode.from(prefs.savedMode(item.id) ?? TravelMode.hint(item.transport)?.rawValue ?? prefs.defaultMode) }
    public func onDetailShown(_ item: TripItem) {
        mode = effectiveMode(item); loadRoute(item)
        flight = FlightUi(text: FlightUpdater.cached(prefs, item.id), checkedAt: FlightUpdater.cachedAt(prefs, item.id))
    }
    public func setMode(_ item: TripItem, _ m: TravelMode) {
        mode = m; prefs.setMode(item.id, m.rawValue); loadRoute(item)
        if item.isFlight { items = CheckoutTravel.build(prefs, events, hotels); reload() }
    }
    public func setUseMyLocation(_ item: TripItem, _ v: Bool) { useMyLocation = v; prefs.useMyLocation = v; loadRoute(item) }
    public func loadRoute(_ item: TripItem) {
        routeTask?.cancel()
        if !item.needsTravel { routeState = RouteState(); return }
        routeState = RouteState(loading: true)
        let all = items, prefer = useMyLocation, m = mode
        routeTask = Task { [weak self] in
            guard let self else { return }
            var origin: Origin? = nil
            if prefer, let f = await self.platform?.currentLocation() { origin = Origin(place: .coord(f.lat, f.lng), label: "My location") }
            if origin == nil { origin = OriginResolver.previousStop(item, all) }
            if origin == nil, let f = await self.platform?.currentLocation() { origin = Origin(place: .coord(f.lat, f.lng), label: "My location") }
            guard let o = origin else {
                self.routeState = RouteState(error: "No starting point yet. Allow location in Travel settings, or add an earlier stop or lodging to the sheet."); return
            }
            do {
                let r = try await RoutesClient.compute(self.env, o.place, .address(item.address), m, eventStart: item.start)
                if Task.isCancelled { return }
                self.routeState = RouteState(route: r, originLabel: o.label,
                                             leaveBy: LeaveBy.compute(item, durationSec: Int(r.durationSec), leaveBufferMin: self.prefs.leaveBufferMin, airportBufferMin: self.prefs.airportBufferMin))
            } catch { if !Task.isCancelled { self.routeState = RouteState(error: error.localizedDescription.ifBlank("Route failed"), originLabel: o.label) } }
        }
    }
    public private(set) var flight = FlightUi()
    public func refreshFlight(_ item: TripItem) async {
        if item.flight.isBlank || flight.loading { return }
        flight.loading = true; flight.error = nil
        do { _ = try await FlightUpdater.refresh(prefs, item, notify: nil, http: env.http); flight = FlightUi(text: FlightUpdater.cached(prefs, item.id), checkedAt: FlightUpdater.cachedAt(prefs, item.id)) }
        catch { flight = FlightUi(text: FlightUpdater.cached(prefs, item.id), error: error.localizedDescription.ifBlank("Lookup failed"), checkedAt: FlightUpdater.cachedAt(prefs, item.id)) }
    }

    // ---- 5.12.0: "Didn't do it" (writes the sheet's Status) ----
    public func setSkipped(_ item: TripItem, _ skipped: Bool) async -> String? {
        guard let id = SheetLinks.extractSheetId(activeTrip?.sheetUrl ?? "") else { return "This trip has no sheet link." }
        guard let c = sheetClient() else { return "Connect your Google account (More > Planner settings) to change the sheet." }
        let key = EditMatch.eventKey(item.date.description, item.start.map { Fmt.clock($0) } ?? "", item.title)
        do {
            if try await c.setEventStatus(id, key, skipped ? "Skipped" : "") { await syncNow(silent: true); return nil }
            return "That row isn't in the sheet any more. Pull down to refresh."
        } catch { return error.localizedDescription }
    }

    // ---- expenses and receipts ----
    public func addExpense(_ category: String, _ amount: Double, _ note: String, date: LocalDate = .now(), receiptPath: String = "",
                           currency: String = "USD", originalAmount: Double = 0, paidBy: String = "") {
        store.addExpense(ExpenseEntity(date: date.description, category: category, amount: amount, note: note, tripId: tripId,
                                       receiptPath: receiptPath, currency: currency, originalAmount: originalAmount, paidBy: paidBy))
        expenses = store.expenses(tripId)
    }
    public func deleteExpense(_ e: ExpenseEntity) {
        if e.receiptPath.isNotBlank { try? FileManager.default.removeItem(atPath: e.receiptPath) }
        store.deleteExpense(e.id); expenses = store.expenses(tripId)
    }
    public struct ReceiptDraft: Sendable { public let path: String, parsed: ParsedReceipt, readOk: Bool }
    public private(set) var scanning = false
    public private(set) var receiptDraft: ReceiptDraft?
    public func scanReceipt(_ file: URL) async {
        scanning = true
        let text = await platform?.recognizeText(file) ?? ""
        let parsed = text.isBlank ? ParsedReceipt(merchant: "", date: nil, total: nil, currency: "", category: "Other") : ReceiptParser.parse(text)
        receiptDraft = ReceiptDraft(path: file.path, parsed: parsed, readOk: text.isNotBlank)
        scanning = false
    }
    public func discardReceipt() { if let d = receiptDraft { try? FileManager.default.removeItem(atPath: d.path) }; receiptDraft = nil }
    public func saveReceipt(_ category: String, usd: Double, note: String, date: LocalDate, currency: String, original: Double, paidBy: String = "") {
        guard let d = receiptDraft else { return }
        addExpense(category, usd, note, date: date, receiptPath: d.path, currency: currency, originalAmount: original, paidBy: paidBy)
        receiptDraft = nil
    }
    public func toUsd(_ amount: Double, _ currency: String) async throws -> Double { amount * (try await CurrencyClient.rate(prefs, currency, "USD", http: env.http)).rate }

    // ---- weather ----
    public private(set) var weather: [LocalDate: DayWeather] = [:]
    public private(set) var weatherLoading = false
    public private(set) var weatherError: String?
    func loadCachedWeather() -> [LocalDate: DayWeather] {
        guard let s = prefs.getStr(prefs.tripKey("weather_json")), let l = try? JSONDecoder().decode([DayWeather].self, from: Data(s.utf8)) else { return [:] }
        return Dictionary(l.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
    }
    public func refreshWeather(force: Bool = false) {
        let days = WeatherClient.planDays(items)
        if days.isEmpty || weatherLoading { return }
        let key = days.map { "\($0.0)@\($0.1)" }.joined(separator: "|")
        let fresh = SheetRepository.nowMs() - prefs.getLong(prefs.tripKey("weather_at")) < 3 * 3600 * 1000
        if !force && fresh && key == prefs.getStr(prefs.tripKey("weather_key")) { return }
        weatherLoading = true; weatherError = nil
        Task {
            do {
                let list = try await WeatherClient.load(prefs, days, country: nil, http: env.http)
                if !list.isEmpty {
                    weather = Dictionary(list.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
                    if let d = try? JSONEncoder().encode(list) { prefs.putStr(prefs.tripKey("weather_json"), String(decoding: d, as: UTF8.self)) }
                    prefs.putStr(prefs.tripKey("weather_key"), key); prefs.putLong(prefs.tripKey("weather_at"), SheetRepository.nowMs())
                }
            } catch { weatherError = weather.isEmpty ? "Weather unavailable offline" : nil }
            weatherLoading = false
        }
    }

    // ---- currency converter ----
    public private(set) var fxFrom: String
    public private(set) var fxTo: String
    public private(set) var fxRate: FxRate?
    public private(set) var fxError: String?
    public private(set) var fxLoading = false
    public private(set) var fxDefaultTo: String
    public func setFxPair(_ from: String, _ to: String) {
        fxFrom = from.uppercased().take(3); fxTo = to.uppercased().take(3)
        prefs.putStr("fx_pair_from", fxFrom); prefs.putStr("fx_pair_to", fxTo)
        Task { await loadRate() }
    }
    public func swapFx() { setFxPair(fxTo, fxFrom) }
    public func setFxDefault(_ code: String) { let c = code.uppercased().take(3); fxDefaultTo = c; prefs.fxDefaultTo = c; setFxPair(fxFrom, c) }
    public func loadRate() async {
        if !CurrencyClient.valid(fxFrom) || !CurrencyClient.valid(fxTo) { fxRate = nil; fxError = "Use 3-letter currency codes like USD or PHP."; return }
        fxLoading = true
        do { fxRate = try await CurrencyClient.rate(prefs, fxFrom, fxTo, http: env.http); fxError = nil } catch { fxRate = nil; fxError = error.localizedDescription }
        fxLoading = false
    }

    // ---- confirmation screenshots ----
    public private(set) var shotsTick = 0
    public func shotsDir(_ key: String) -> URL { env.dir("confirm_shots").appendingPathComponent("\(tripId)/\(key)", isDirectory: true) }
    public func shotsFor(_ key: String) -> [URL] {
        _ = shotsTick
        let d = shotsDir(key)
        return ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    public var shotKeys: Set<String> {
        _ = shotsTick
        let d = env.dir("confirm_shots").appendingPathComponent("\(tripId)", isDirectory: true)
        return Set(((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { !shotsFor($0).isEmpty })
    }
    /// Saves already-encoded JPEG data (the app scales and orients the picked photos). Returns the message to show, if any.
    @discardableResult public func addShots(_ key: String, jpegs: [Data]) -> String? {
        let d = shotsDir(key); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let before = shotsFor(key).count
        var added = 0
        for (i, j) in jpegs.enumerated() where before + added < ConfirmShots.MAX_PER_ITEM && !j.isEmpty {
            let name = String(format: "%014lld_%d.jpg", SheetRepository.nowMs(), i)
            if (try? j.write(to: d.appendingPathComponent(name), options: .atomic)) != nil { added += 1 }
        }
        shotsTick += 1
        let m: String? = added == 0 && before >= ConfirmShots.MAX_PER_ITEM ? "This already has \(ConfirmShots.MAX_PER_ITEM) screenshots. Delete one to add another."
            : added == 0 ? "Couldn't read that picture. Try a screenshot or photo from your library."
            : added < jpegs.count ? "Added \(added). Each item can keep \(ConfirmShots.MAX_PER_ITEM) screenshots." : nil
        if let m { syncMessage = m }
        return m
    }
    public func deleteShot(_ f: URL) {
        let root = env.dir("confirm_shots").standardizedFileURL.path
        guard f.standardizedFileURL.path.hasPrefix(root + "/") else { return }
        try? FileManager.default.removeItem(at: f)
        shotsTick += 1
    }

    // ---- document vault ----
    public private(set) var vaultUnlocked = false
    public private(set) var vaultDocs: [VaultDoc] = []
    public private(set) var expiryTick = 0
    var vaultDir: URL { env.dir("vault") }
    func vaultIndex() -> [VaultDoc] {
        guard let d = try? Data(contentsOf: vaultDir.appendingPathComponent("index.json")), let l = try? JSONDecoder().decode([VaultDoc].self, from: d) else { return [] }
        return l.sorted { $0.addedAt > $1.addedAt }
    }
    func saveVault(_ l: [VaultDoc]) { if let d = try? JSONEncoder().encode(l) { try? d.write(to: vaultDir.appendingPathComponent("index.json"), options: .atomic) } }
    public func vaultFile(_ id: String) -> URL { vaultDir.appendingPathComponent("\(id).bin") }
    public func unlockVault() { vaultUnlocked = true; vaultDocs = vaultIndex() }
    public func lockVault() { vaultUnlocked = false }
    public func importDoc(_ data: Data, name: String, mime: String, label: String) {
        guard mime == "application/pdf" || mime.hasPrefix("image/") else { syncMessage = "Only PDF and photo files can be added."; return }
        guard Int64(data.count) <= VaultDoc.MAX_BYTES else { syncMessage = "That file is over 25 MB."; return }
        let id = UUID().uuidString.lowercased()
        do { try data.write(to: vaultFile(id), options: [.atomic, .completeFileProtection]) } catch { syncMessage = "Couldn't add that file"; return }
        saveVault(vaultIndex() + [VaultDoc(id: id, label: label, name: name, mime: mime, addedAt: SheetRepository.nowMs())])
        vaultDocs = vaultIndex()
    }
    public func deleteDoc(_ id: String) { try? FileManager.default.removeItem(at: vaultFile(id)); saveVault(vaultIndex().filter { $0.id != id }); vaultDocs = vaultIndex() }
    public func setDocExpiry(_ id: String, _ iso: String) { saveVault(vaultIndex().map { var d = $0; if d.id == id { d.expires = iso }; return d }); vaultDocs = vaultIndex(); expiryTick += 1 }
    public func expiryWarnings() -> [Expiry.Warning] {
        _ = expiryTick
        let today = LocalDate.now()
        let end = items.map { $0.date }.max().flatMap { $0 < today ? nil : $0 }
        return Expiry.check(vaultIndex(), today: today, tripEnd: end)
    }

    // ---- Pro ----
    public func setPro(_ on: Bool) { isPro = on; prefs.isProCached = on }
}
