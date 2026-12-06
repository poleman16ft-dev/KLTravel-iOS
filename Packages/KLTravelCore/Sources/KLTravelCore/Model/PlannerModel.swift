import Foundation
import Observation

// Port of planner/ui/AppViewModel.kt: the Add form, the email Inbox, trips, Planner settings, Fix sheet and the KL Master Config.
// Not ported: "Auto-create Places key" (Google Cloud project automation) -- on iPhone the key comes from Travel settings or the setup link.

public struct PickOption { public let label: String, detail: String, apply: () -> Void }
public struct PickList { public let title: String, options: [PickOption] }
public struct SheetFixReport: Sendable, Equatable { public let structural: [String], filled: [String], unresolved: [String] }
public struct InboxItem: Identifiable, Sendable {
    public let id: Int, draft: Draft
    public var selected: Bool, already: Bool
    public let problems: [String], trip: PlannerTrip?
}
public enum FormKind: Sendable { case ACTIVITY, TRAVEL, LODGING }

/// Lets the Planner change trips through Travel, so Travel's screens follow.
@MainActor public protocol TripHost: AnyObject {
    func hostAddTrip(_ name: String, _ sheetUrl: String)
    func hostDeleteTrip(_ sheetId: String)
    func hostSelectTrip(_ sheetId: String)
    func hostSyncTravel()
}

@MainActor @Observable
public final class PlannerModel {
    public let store: PlannerStore
    public var transport: Transport
    @ObservationIgnored public var imapStream: () -> ImapStream
    @ObservationIgnored public weak var tripHost: TripHost?
    @ObservationIgnored public weak var platform: TravelPlatform?
    /// Google sign-in for Sheets/Drive (set by the app). Nil = not signed in.
    @ObservationIgnored public var google: TokenSource?
    /// Opens a sign-in page and returns the redirect URL (ASWebAuthenticationSession), or nil when cancelled.
    @ObservationIgnored public var openAuthSession: ((String, String) async -> String?)?
    @ObservationIgnored public var travelPrefs: Prefs
    @ObservationIgnored public var bundleId = "com.kl.travel"

    public var placesKey: String
    public var flightKey: String
    public var claudeKey: String
    public var claudeModel: String
    public var searchDays: Int
    public var searchMax: Int
    public var accounts: [EmailAccount]
    public private(set) var placesKeyVerified: Bool
    public private(set) var flightKeyVerified: Bool
    public private(set) var claudeKeyVerified: Bool
    public var googleAccountEmail: String
    public private(set) var googleLastConnectedAt: Int64?
    public var trips: [PlannerTrip]
    public var activeTripId: String
    public var activeTrip: PlannerTrip? { trips.first { $0.sheetId == activeTripId } }
    public var recentEvents: [[String]] = []
    public var recentLodging: [[String]] = []
    public var formKind: FormKind = .ACTIVITY
    public var isLodging: Bool { formKind == .LODGING }
    public var event: EventRow
    public var lodging = LodgingRow()
    public var formProblems: [String] = []
    var editingDraftKey: String?
    public struct EditTarget: Sendable, Equatable { public let tab: String, rowNum: Int, original: [String] }
    public private(set) var editing: EditTarget?
    public var inbox: [InboxItem] = []
    public var scanLog: [String] = []
    public var busy: String?
    public var snack: String?
    @ObservationIgnored public var pickStore: PickList?
    public var pickTick = 0
    public var pick: PickList? { get { _ = pickTick; return pickStore } set { pickStore = newValue; pickTick += 1 } }
    public var goToTab: Int?
    public var fixReport: SheetFixReport?
    public var masterConfigStatus: String?
    public private(set) var masterConfigTick = 0
    public private(set) var masterConfigBusy = false
    public var lastEmails: [(EmailMessage, String)] = []
    public var mailFolders: [MailFolder] = []
    public var mailFoldersAccount = ""

    public init(store: PlannerStore, travelPrefs: Prefs, transport: Transport = URLSessionTransport.shared, imapStream: @escaping () -> ImapStream) {
        self.store = store; self.travelPrefs = travelPrefs; self.transport = transport; self.imapStream = imapStream
        placesKey = store.placesKey; flightKey = store.flightKey; claudeKey = store.claudeKey; claudeModel = store.claudeModel
        searchDays = store.searchDays; searchMax = store.searchMax; accounts = store.accounts()
        placesKeyVerified = store.placesKeyVerified; flightKeyVerified = store.flightKeyVerified; claudeKeyVerified = store.claudeKeyVerified
        googleAccountEmail = store.googleAccountEmail
        googleLastConnectedAt = store.googleLastConnectedAt > 0 ? store.googleLastConnectedAt : nil
        trips = store.trips()
        activeTripId = store.activeTripId.ifEmpty(store.trips().first?.sheetId ?? "")
        event = EventRow(date: LocalDate.now().description, type: "Activity")
    }

    var imap: ImapClient { ImapClient(makeStream: imapStream) }
    public func reloadFromStore() { placesKey = store.placesKey; claudeKey = store.claudeKey; claudeModel = store.claudeModel; searchDays = store.searchDays; searchMax = store.searchMax; refreshTripsFromTravel() }
    public func saveSearchDays(_ v: Int) { searchDays = v; store.searchDays = v }
    public func saveSearchMax(_ v: Int) { searchMax = v; store.searchMax = v }
    func depth(_ entire: Bool) -> SearchDepth { entire ? .ENTIRE : .of(searchDays, searchMax) }
    func stamp() -> String { Fmt.clock(LocalDateTime.now()) }

    func sheetClient() -> SheetClient? {
        guard let g = google, g.signedIn else {
            DebugLog.log("sheetClient: no Google account connected yet, refusing")
            snack = "Connect your Google account first (Planner settings, step 1)"; return nil
        }
        let c = SheetClient(transport) { try await g.accessToken() }
        c.log = { DebugLog.log($0) }
        return c
    }
    func tripsMatchingDate(_ date: String) -> [PlannerTrip] {
        if date.isBlank { return [] }
        return trips.filter { $0.startDate.isNotBlank && $0.endDate.isNotBlank && date >= $0.startDate && date <= $0.endDate }
    }
    func tripForDate(_ date: String) -> PlannerTrip? { let m = tripsMatchingDate(date); return m.count == 1 ? m[0] : activeTrip }

    /// Runs [work] with the busy label shown; errors become the snack (or [onFail]).
    func task<T>(_ label: String, _ work: @escaping () async throws -> T, _ onOk: @escaping (T) -> Void, onFail: ((String) -> Void)? = nil) {
        busy = label
        DebugLog.log("action started: \(label)")
        Task {
            do { let v = try await work(); busy = nil; DebugLog.log("action finished: \(label) -> ok"); onOk(v) }
            catch {
                busy = nil
                let err = error.localizedDescription
                DebugLog.log("action finished: \(label) -> failed: \(err)")
                if let onFail { onFail(err) } else { snack = err }
            }
        }
    }
    /// Waits for the running task (tests).
    public func idle() async { while busy != nil { try? await Task.sleep(nanoseconds: 1_000_000) } }

    // ---- keys ----
    public func travelMapsKey() -> String { store.travelMapsKey }
    public func savePlacesKey(_ v: String) { if placesKeyVerified && v.trimmed != store.placesKey { placesKeyVerified = false; store.placesKeyVerified = false }; placesKey = v; store.placesKey = v }
    public func saveFlightKey(_ v: String) { if flightKeyVerified && v.trimmed != store.flightKey { flightKeyVerified = false; store.flightKeyVerified = false }; flightKey = v; store.flightKey = v }
    public func saveClaudeKey(_ v: String) { if claudeKeyVerified && v.trimmed != store.claudeKey { claudeKeyVerified = false; store.claudeKeyVerified = false }; claudeKey = v; store.claudeKey = v }
    public func saveClaudeModel(_ v: String) { claudeModel = v; store.claudeModel = v }
    func markPlacesKeyVerified() { if !placesKeyVerified { placesKeyVerified = true; store.placesKeyVerified = true } }
    func markFlightKeyVerified() { if !flightKeyVerified { flightKeyVerified = true; store.flightKeyVerified = true } }
    func markClaudeKeyVerified() { if !claudeKeyVerified { claudeKeyVerified = true; store.claudeKeyVerified = true } }

    // ---- Google account ----
    func recordConnected(_ user: String) {
        let now = SheetRepository.nowMs()
        store.googleLastConnectedAt = now; googleLastConnectedAt = now
        snack = "Connected as \(user.ifBlank(googleAccountEmail.ifBlank("your Google account")))"
    }
    public func testScript() {
        guard let c = sheetClient() else { return }
        task("Testing…", { try await c.pingWithRetry() }, { [weak self] r in self?.recordConnected(r.user) })
    }
    /// "Connect Google Account": the app supplies the Google OAuth client id (an iOS client in the KL Cloud project).
    public func connectGoogleAccount(clientId: String) async {
        guard clientId.isNotBlank else { snack = "Google sign-in isn't set up in this build yet (no iOS client ID)."; return }
        guard let open = openAuthSession else { snack = "Couldn't start Google sign-in right now"; return }
        let p = OAuthProvider.google(clientId: clientId), pkce = OAuth.newPkce(), state = OAuth.newState()
        guard let redirect = await open(OAuth.authorizeUrl(p, pkce, state), p.callbackScheme) else { return }
        do {
            guard let code = try OAuth.code(fromRedirect: redirect, state: state) else { return }
            let t = try await OAuth.exchangeCode(transport, p, code: code, verifier: pkce.verifier)
            google?.store(t)
            store.googleAccountEmail = t.email; googleAccountEmail = t.email
            testScript()
            await syncMasterConfig(overwrite: false)
        } catch { snack = error.localizedDescription }
    }
    public func disconnectGoogleAccount() {
        google?.signOut()
        googleAccountEmail = ""; store.googleAccountEmail = ""; store.googleLastConnectedAt = 0; googleLastConnectedAt = nil
    }

    // ---- KL Master Config ----
    func masterKnown(_ email: String) -> [(String, String)] {
        let p = travelPrefs
        return MasterConfig.known(email: email, packageName: bundleId, sha1: "", mapsKey: p.mapsKey, flightProvider: p.flightProvider, flightKey: p.flightKey,
                                  version: platform?.appVersion ?? "", projectId: store.googlePlacesProjectId)
    }
    func fingerprint(_ m: [(String, String)]) -> String { m.map { "\($0.0)=\($0.1)" }.joined(separator: "|").javaHashHex }
    func signedInEmail() -> String? { google?.signedIn == true ? googleAccountEmail.ifBlank(google?.email ?? "") : nil }
    public func masterConfigOnStart() async {
        guard let email = signedInEmail() else { return }
        if travelPrefs.masterConfigSyncedAt > 0 && travelPrefs.masterConfigFingerprint == fingerprint(masterKnown(email)) { return }
        await syncMasterConfig(overwrite: false)
    }
    public func syncMasterConfig(overwrite: Bool) async {
        guard let email = signedInEmail(), let g = google else { return }
        let p = travelPrefs
        let client = MasterConfigClient(transport, accessToken: { try await g.accessToken() }, email: email)
        masterConfigBusy = true
        do {
            let read = try await client.sync(savedId: p.masterConfigId, known: masterKnown(email), packageName: bundleId, version: platform?.appVersion ?? "", sha1: "", projectId: store.googlePlacesProjectId)
            masterConfigBusy = false
            p.masterConfigId = read.sheetId
            let fields = [
                MasterConfig.Field(MasterConfig.API_KEY, "Google Maps key", p.mapsKey, valid: { MapsKey.isWellFormed($0) }, apply: { p.mapsKey = $0 }),
                MasterConfig.Field(MasterConfig.FLIGHT_KEY, "Flight updates key", p.flightKey, valid: MasterConfig.flightKeyValid, apply: { p.flightKey = $0 }),
                MasterConfig.Field(MasterConfig.FLIGHT_PROVIDER, "Flight data provider", p.flightKey.isBlank ? "" : p.flightProvider, valid: MasterConfig.providerValid, apply: { p.flightProvider = $0 }),
            ]
            let changed = MasterConfig.applyToApp(read.values, fields, overwrite: overwrite)
            if !changed.isEmpty { masterConfigTick += 1 }
            p.masterConfigSyncedAt = SheetRepository.nowMs(); p.masterConfigFingerprint = fingerprint(masterKnown(email))
            let owner = read.values[MasterConfig.GOOGLE_ACCOUNT] ?? ""
            masterConfigStatus = (read.created ? "Made your KL Master Config in your Google Drive (private) and saved this app's setup in it." : "Checked your KL Master Config.") +
                (changed.isEmpty ? " Nothing new for the app." : " Filled in: \(changed.joined(separator: ", ")).") +
                (owner.isNotBlank && !owner.equalsIgnoreCase(email) ? " Note: its KL Travel tab is for \(owner), but you're signed in as \(email)." : "")
        } catch {
            masterConfigBusy = false
            masterConfigStatus = (error as? MasterConfigException)?.message ?? "Couldn't check your KL Master Config right now. KL Travel keeps working as it is."
        }
    }

    // ---- Outlook ----
    public func connectOutlookAccount() async {
        guard let open = openAuthSession else { snack = "Couldn't start Outlook sign-in right now"; return }
        let p = OAuthProvider.microsoft, pkce = OAuth.newPkce(), state = OAuth.newState()
        guard let redirect = await open(OAuth.authorizeUrl(p, pkce, state), p.callbackScheme) else { return }
        do {
            guard let code = try OAuth.code(fromRedirect: redirect, state: state) else { return }
            busy = "Testing Outlook sign-in…"
            let r = try await OAuth.exchangeCode(transport, p, code: code, verifier: pkce.verifier)
            _ = try await OutlookApiClient(transport) { r.accessToken }.testConnection(knownEmail: r.email)
            busy = nil
            let acc = EmailAccount(id: "outlook-oauth", label: "Outlook", provider: "outlook", host: "graph.microsoft.com", port: 0, user: r.email, password: "",
                                   folder: "INBOX", oauth: true, refreshToken: r.refreshToken)
            accounts = accounts.filter { $0.id != acc.id } + [acc]; store.saveAccounts(accounts)
            snack = "Connected Outlook as \(r.email.ifBlank("your Microsoft account"))"
        } catch { busy = nil; snack = "Couldn't connect Outlook: \(error.localizedDescription)" }
    }
    func outlookToken(_ acc: EmailAccount) async throws -> String {
        let r = try await OAuth.refresh(transport, .microsoft, refreshToken: acc.refreshToken)
        if r.refreshToken != acc.refreshToken {
            accounts = accounts.map { var a = $0; if a.id == acc.id { a.refreshToken = r.refreshToken }; return a }; store.saveAccounts(accounts)
        }
        return r.accessToken
    }
    func outlook(_ acc: EmailAccount) throws -> OutlookApiClient {
        if acc.provider == "gmail" { throw MailException("One-tap Gmail was removed. Delete this account and add it again as \"Gmail (app password)\".") }
        if acc.provider != "outlook" { throw MailException("Unknown account type \"\(acc.provider)\"") }
        if acc.refreshToken.isBlank { throw MailException("Reconnect Outlook (Planner settings)") }
        return OutlookApiClient(transport) { [weak self] in guard let self else { throw MailException("Closed") }; return try await self.outlookToken(acc) }
    }
    func testMail(_ acc: EmailAccount) async throws -> String { acc.oauth ? try await outlook(acc).testConnection(knownEmail: acc.user) : try await imap.testConnection(acc) }
    func fetchMail(_ acc: EmailAccount, _ depth: SearchDepth) async throws -> [EmailMessage] {
        acc.oauth ? try await outlook(acc).fetchCandidates(depth) : try await imapRetry(acc) { try await self.imap.fetchCandidates(acc, depth) }
    }
    func imapRetry<T>(_ acc: EmailAccount, _ block: @escaping () async throws -> T) async throws -> T {
        do { return try await NetRetry.run("imap \(acc.host)") { try await block() } }
        catch { if NetRetry.isBlip(error) { throw MailException(NetRetry.explain(error, host: acc.host)) }; throw error }
    }

    public func addAccount(_ acc: EmailAccount) {
        let c = imap
        task("Testing sign-in…", { try await c.testConnection(acc) }, { [weak self] r in
            guard let self else { return }
            self.accounts = self.accounts.filter { $0.id != acc.id } + [acc]; self.store.saveAccounts(self.accounts); self.snack = "Saved. \(r)"
        }, onFail: { [weak self] e in self?.snack = "Not saved: \(e)" })
    }
    public func removeAccount(_ id: String) { accounts = accounts.filter { $0.id != id }; store.saveAccounts(accounts) }
    public func testAccount(_ acc: EmailAccount) { task("Testing…", { try await self.testMail(acc) }, { [weak self] in self?.snack = $0 }) }
    public func debugLogText() -> String { DebugLog.shared.text }
    public func clearDebugLog() { DebugLog.shared.clear(); snack = "Debug log cleared" }

    // ---- trips ----
    public func refreshTripsFromTravel() {
        trips = store.trips()
        let a = store.activeTripId
        if a != activeTripId { activeTripId = a; recentEvents = []; recentLodging = [] }
    }
    public func selectTrip(_ id: String) {
        if let h = tripHost, !id.isEmpty, id != store.activeTripId { h.hostSelectTrip(id) } else { store.activeTripId = id }
        activeTripId = id; recentEvents = []; recentLodging = []
    }
    func addTrip(_ t: PlannerTrip) {
        store.saveTrips(store.trips().filter { $0.sheetId != t.sheetId } + [t])
        if !store.trips().contains(where: { $0.sheetId == t.sheetId }) { if let h = tripHost { h.hostAddTrip(t.name, t.url) } else { store.addTravelTrip(t.name, t.url) } }
        refreshTripsFromTravel(); selectTrip(t.sheetId)
    }
    public func removeTrip(_ id: String) {
        if let h = tripHost { h.hostDeleteTrip(id) } else { store.removeTravelTrip(id) }
        refreshTripsFromTravel()
        if activeTripId == id { selectTrip(trips.first?.sheetId ?? "") }
    }
    func range(_ s: String, _ e: String) -> (String, String) { (Normalize.date(s) ?? s.trimmed, Normalize.date(e) ?? e.trimmed) }
    public func addTripFromLink(_ name: String, _ link: String, startDate: String = "", endDate: String = "") {
        guard let id = Links.sheetId(link) else { snack = "That does not look like a Google Sheets link"; return }
        guard let c = sheetClient() else { return }
        let (sd, ed) = range(startDate, endDate)
        task("Checking the sheet…", { try await c.validate(id) }, { [weak self] info in
            guard let self else { return }
            self.addTrip(PlannerTrip(name: name.trimmed.ifEmpty(info.title), sheetId: id, url: Links.sheetUrl(id), startDate: sd, endDate: ed))
            self.snack = "Added \(info.title) at \(self.stamp())"
        })
    }
    public func createTrip(_ name: String, startDate: String = "", endDate: String = "") {
        guard let c = sheetClient() else { return }
        let (sd, ed) = range(startDate, endDate)
        task("Copying the template…", { try await c.createTrip(name.trimmed) }, { [weak self] t in
            guard let self else { return }
            self.addTrip(PlannerTrip(name: t.name, sheetId: t.id, url: t.url, startDate: sd, endDate: ed))
            self.snack = "Created \"\(t.name)\" from template v\(Schema.TEMPLATE_VERSION) at \(self.stamp()). Paste its link into KL Travel."
        })
    }
    public func updateTripDates(_ sheetId: String, _ s: String, _ e: String) {
        let (sd, ed) = range(s, e)
        trips = trips.map { $0.sheetId == sheetId ? PlannerTrip(name: $0.name, sheetId: $0.sheetId, url: $0.url, startDate: sd, endDate: ed) : $0 }
        store.saveTrips(trips); snack = "Dates saved"
    }
    public func refreshRecent() {
        guard let t = activeTrip, let c = sheetClient() else { return }
        task("Loading rows…", { (try await c.recent(t.sheetId, Schema.TAB_EVENTS, n: 12), try await c.recent(t.sheetId, Schema.TAB_LODGING, n: 8)) },
             { [weak self] r in self?.recentEvents = r.0; self?.recentLodging = r.1 })
    }

    // ---- Fix sheet ----
    static func withSet(_ r: [String], _ i: Int, _ v: String) -> [String] { var x = r; while x.count <= i { x.append("") }; x[i] = v; return x }
    public func fixSheet() {
        guard let trip = activeTrip else { snack = "Pick a trip first"; return }
        guard let client = sheetClient() else { return }
        let pk = placesKey.ifBlank(store.travelMapsKey), fk = flightKey, http = transport, bundle = bundleId
        task("Fixing \(trip.name)…", {
            var structural: [String] = [], filled: [String] = [], unresolved: [String] = []
            var placesUsed = false, flightUsed = false, blocked = Set<String>()
            for tab in [Schema.TAB_EVENTS, Schema.TAB_LODGING] {
                let fix = try await client.fixStructure(trip.sheetId, tab)
                if !fix.blockedByColumns.isEmpty {
                    blocked.insert(tab)
                    unresolved.append("\(tab): couldn't restructure automatically -- column(s) \(fix.blockedByColumns.map { "\"\($0)\"" }.joined(separator: ", ")) aren't part of the template and still have data in them. Move that data by hand first, then try Fix sheet again.")
                } else {
                    if !fix.addedColumns.isEmpty { structural.append("\(tab): added \(fix.addedColumns.map { "\"\($0)\"" }.joined(separator: ", "))") }
                    if !fix.movedColumns.isEmpty { structural.append("\(tab): repositioned \(fix.movedColumns.map { "\"\($0)\"" }.joined(separator: ", ")) to match the template") }
                }
            }
            func fixDates(_ tabTitle: String, _ tab: String, _ rows: [[String]]) async {
                do { let n = try await client.fixDateCells(trip.sheetId, tabTitle, tab, rows)
                    if n > 0 { structural.append("\(tab): \(n) date\(n == 1 ? "" : "s") showed as a number (like 46352) -- now shown as dates") } }
                catch { unresolved.append("\(tab): couldn't set the date format (\(error.localizedDescription))") }
            }
            if !blocked.contains(Schema.TAB_LODGING) {
                let (lt, rows) = try await client.rawRows(trip.sheetId, Schema.TAB_LODGING, width: SheetClient.LODGING_HEADERS.count)
                await fixDates(lt, Schema.TAB_LODGING, rows)
                for (i, r) in rows.dropFirst().enumerated() {
                    let rowNum = i + 2
                    if r.allSatisfy({ $0.isBlank }) { continue }
                    let name = (r.getOrNil(0) ?? "").trimmed
                    if name.isBlank { unresolved.append("Lodging row \(rowNum): no name -- can't identify this entry, needs manual entry"); continue }
                    let address = r.getOrNil(1) ?? "", phone = r.getOrNil(7) ?? "", website = r.getOrNil(10) ?? "", type = r.getOrNil(11) ?? ""
                    var row = r, changed = false, now: [String] = []
                    if address.isBlank || phone.isBlank || type.isBlank {
                        if pk.isBlank {
                            let missing = [address.isBlank ? "address" : nil, phone.isBlank ? "phone" : nil, type.isBlank ? "type" : nil].compactMap { $0 }.joined(separator: "/")
                            unresolved.append("Lodging row \(rowNum) (\(name)): missing \(missing) -- add your Google Maps key in Travel settings to auto-fill this")
                        } else if let place = (try? await PlacesClient(http, apiKey: pk, bundleId: bundle).search(name))?.first {
                            placesUsed = true
                            if address.isBlank { if place.address.isNotBlank { row = Self.withSet(row, 1, place.address); now.append("address"); changed = true } else { unresolved.append("Lodging row \(rowNum) (\(name)): found the place but it has no address on file") } }
                            if phone.isBlank { if place.phone.isNotBlank { row = Self.withSet(row, 7, place.phone); now.append("phone"); changed = true } else { unresolved.append("Lodging row \(rowNum) (\(name)): found the place but it has no phone number on file") } }
                            if type.isBlank { if let t = PlacesClient.lodgingType(place.types) { row = Self.withSet(row, 11, t); now.append("type (\(t))"); changed = true } else { unresolved.append("Lodging row \(rowNum) (\(name)): couldn't tell the lodging type from this place -- set it by hand") } }
                        } else { unresolved.append("Lodging row \(rowNum) (\(name)): couldn't find this place to fill in its missing fields") }
                    }
                    if website.isBlank, let u = HotelChains.manageBookingUrl(name) { row = Self.withSet(row, 10, u); now.append("website (recognized chain)"); changed = true }
                    if !now.isEmpty { filled.append("Lodging row \(rowNum) (\(name)): filled \(now.joined(separator: ", "))") }
                    if changed { try await client.writeRow(trip.sheetId, lt, Schema.TAB_LODGING, rowNum, row) }
                }
            }
            if !blocked.contains(Schema.TAB_EVENTS) {
                let (et, rows) = try await client.rawRows(trip.sheetId, Schema.TAB_EVENTS, width: SheetClient.EVENT_HEADERS.count)
                await fixDates(et, Schema.TAB_EVENTS, rows)
                for (i, r) in rows.dropFirst().enumerated() {
                    let rowNum = i + 2
                    if r.allSatisfy({ $0.isBlank }) { continue }
                    let date = r.getOrNil(0) ?? "", type = r.getOrNil(3) ?? "", title = r.getOrNil(4) ?? "", flightNo = r.getOrNil(7) ?? "", aircraft = r.getOrNil(13) ?? ""
                    if title.isBlank { unresolved.append("Events row \(rowNum): no title -- can't identify this entry, needs manual entry"); continue }
                    if date.isBlank { unresolved.append("Events row \(rowNum) (\(title)): date blank -- can't infer, needs manual entry") }
                    var row = r, changed = false, now: [String] = []
                    if type.isBlank {
                        if flightNo.isNotBlank { row = Self.withSet(row, 3, "Flight"); now.append("type (Flight, from the flight #)"); changed = true }
                        else { unresolved.append("Events row \(rowNum) (\(title)): type blank -- can't infer without a flight #, needs manual entry") }
                    }
                    if aircraft.isBlank && flightNo.isNotBlank && date.isNotBlank {
                        if fk.isBlank { unresolved.append("Events row \(rowNum) (\(title)): aircraft blank -- add a Flight API key in Planner settings to auto-fill this") }
                        else {
                            let match = (try? await PlannerFlightClient(http, apiKey: fk).lookup(flightNo, date))?.first
                            if match != nil { flightUsed = true }
                            if let a = match?.aircraft, a.isNotBlank { row = Self.withSet(row, 13, a); now.append("aircraft"); changed = true }
                            else { unresolved.append("Events row \(rowNum) (\(title)): couldn't look up aircraft for \(flightNo) on \(date)") }
                        }
                    }
                    if !now.isEmpty { filled.append("Events row \(rowNum) (\(title)): filled \(now.joined(separator: ", "))") }
                    if changed { try await client.writeRow(trip.sheetId, et, Schema.TAB_EVENTS, rowNum, row) }
                }
            }
            return (SheetFixReport(structural: structural, filled: filled, unresolved: unresolved), placesUsed, flightUsed)
        }, { [weak self] r in
            guard let self else { return }
            if r.1 { self.markPlacesKeyVerified() }
            if r.2 { self.markFlightKeyVerified() }
            self.fixReport = r.0
            let n = r.0.unresolved.count
            self.snack = n == 0 ? "Fixed \(trip.name) at \(self.stamp()) -- everything matched the template" : "Fixed \(trip.name) at \(self.stamp()) -- \(n) thing\(n == 1 ? "" : "s") need your attention"
        })
    }

    // ---- the Add form ----
    public func chooseKind(_ k: FormKind) {
        formKind = k
        switch k {
        case .ACTIVITY: if Schema.isTravelType(event.type) || event.type.isBlank || event.type.equalsIgnoreCase("Lodging") { event.type = "Activity"; event.flightNo = ""; event.seat = ""; event.aircraft = ""; event.cabin = "" }
        case .TRAVEL: if !Schema.isTravelType(event.type) { event.type = "Flight" }
        case .LODGING: break
        }
        formProblems = []
    }
    public func clearForm() {
        event = EventRow(date: LocalDate.now().description, type: formKind == .TRAVEL ? "Flight" : "Activity")
        lodging = LodgingRow(); formProblems = []; editingDraftKey = nil; editing = nil
    }
    public func startEdit(_ key: EditMatch.Key) {
        refreshTripsFromTravel()
        guard let trip = activeTrip else { snack = "Pick a trip first"; return }
        guard let c = sheetClient() else { return }
        let width = key.tab == Schema.TAB_EVENTS ? Schema.EVENT_HEADERS.count : Schema.LODGING_HEADERS.count
        task("Finding it in the sheet…", {
            let (_, rows) = try await c.rawRows(trip.sheetId, key.tab, width: width)
            guard let n = EditMatch.find(rows, key) else { throw KLError("Couldn't find this entry in \(trip.name)'s sheet. It may have been changed there; sync and try again.") }
            return (n, rows[n - 1])
        }, { [weak self] r in
            guard let self else { return }
            if key.tab == Schema.TAB_EVENTS {
                let e = EditMatch.eventFromCells(r.1)
                self.formKind = Schema.isTravelType(e.type) || e.flightNo.isNotBlank ? .TRAVEL : .ACTIVITY; self.event = e
            } else { self.formKind = .LODGING; self.lodging = EditMatch.lodgingFromCells(r.1) }
            self.editingDraftKey = nil; self.formProblems = []
            self.editing = EditTarget(tab: key.tab, rowNum: r.0, original: r.1); self.goToTab = 0
        })
    }
    public func cancelEdit() { clearForm() }
    func saveEdit(_ target: EditTarget, _ cells: [String]) {
        guard let trip = activeTrip else { snack = "Pick a trip first"; return }
        guard let c = sheetClient() else { return }
        task("Updating…", {
            let (tabTitle, rows) = try await c.rawRows(trip.sheetId, target.tab, width: cells.count)
            let key = EditMatch.keyOf(target.tab, target.original)
            let cur = rows.getOrNil(target.rowNum - 1)
            guard let n = (cur != nil && EditMatch.keyOf(target.tab, cur!) == key) ? target.rowNum : EditMatch.find(rows, key) else {
                throw KLError("This entry is no longer in the sheet, so nothing was changed.")
            }
            try await c.writeRow(trip.sheetId, tabTitle, target.tab, n, cells)
            return n
        }, { [weak self] _ in
            guard let self else { return }
            self.snack = "Updated in \(trip.name) at \(self.stamp())"; self.clearForm(); self.tripHost?.hostSyncTravel()
        })
    }
    public func saveForm() {
        let tab: String, cells: [String]
        if isLodging { let r = lodging.normalized(); lodging = r; formProblems = r.problems(); tab = Schema.TAB_LODGING; cells = r.toCells() }
        else { let r = event.normalized(); event = r; formProblems = r.problems(); tab = Schema.TAB_EVENTS; cells = r.toCells() }
        if let t = editing, t.tab == tab { saveEdit(t, cells); return }
        guard let trip = activeTrip else { snack = "Pick a trip first"; return }
        guard let c = sheetClient() else { return }
        let draftKey = editingDraftKey
        task("Saving…", { try await c.append(trip.sheetId, tab, [cells]) }, { [weak self] r in
            guard let self else { return }
            if let k = draftKey { self.store.markImported([k]); self.inbox = self.inbox.map { var x = $0; if x.draft.key() == k { x.already = true; x.selected = false }; return x } }
            self.snack = r.appended > 0 ? "Saved to \(trip.name) at \(self.stamp())" : "Already in the sheet, so nothing was added"
            if r.appended > 0 {
                let keepDate = self.event.date, keepType = self.event.type
                self.clearForm()
                if !self.isLodging { self.event.date = keepDate; self.event.type = keepType.ifBlank(self.event.type) }
            }
        })
    }
    public func lookupFlight() {
        let e = event.normalized(), c = PlannerFlightClient(transport, apiKey: flightKey)
        task("Looking up \(e.flightNo)…", { try await c.lookup(e.flightNo, e.date) }, { [weak self] list in
            guard let self else { return }
            self.markFlightKeyVerified()
            if list.isEmpty { self.snack = "No flight found for \(e.flightNo) on \(e.date)" }
            else if list.count == 1 { self.applyFlight(list[0]) }
            else { self.pick = PickList(title: "Which flight?", options: list.map { f in PickOption(label: "\(f.flightNo) \(f.depCode) > \(f.arrCode)", detail: "\(f.depTime) to \(f.arrTime)  \(f.aircraft)") { [weak self] in self?.applyFlight(f) } }) }
        })
    }
    func applyFlight(_ f: FlightInfo) {
        let airline = PlannerAirlines.name(f.flightNo.take(2))
        event.type = "Flight"; event.flightNo = f.flightNo; event.title = "\(airline) \(f.flightNo) - \(f.depCode) > \(f.arrCode)"
        event.startTime = f.depTime.ifEmpty(event.startTime); event.endTime = f.arrTime.ifEmpty(event.endTime)
        event.location = "\(f.depAirport) (\(f.depCode))".trimmed; event.address = f.depAirport.ifEmpty(event.address); event.aircraft = f.aircraft.ifEmpty(event.aircraft)
        pick = nil; snack = "Filled from \(f.flightNo). Check the times before saving."
    }
    public func findPlaceForEvent() { searchPlaces(event.location.ifBlank(event.title), "Which place?") { [weak self] p in self?.event.location = p.name; self?.event.address = p.address; self?.pick = nil } }
    public func findPlaceForLodging() {
        searchPlaces("\(lodging.name) \(lodging.type.ifBlank("hotel"))", "Which place?") { [weak self] p in
            guard let self else { return }
            self.lodging.name = p.name; self.lodging.address = p.address; self.lodging.phone = p.phone.ifEmpty(self.lodging.phone); self.pick = nil
        }
    }
    func searchPlaces(_ q: String, _ title: String, _ apply: @escaping (PlannerPlace) -> Void) {
        let c = PlacesClient(transport, apiKey: placesKey.ifBlank(store.travelMapsKey), bundleId: bundleId)
        task("Searching…", { try await c.search(q) }, { [weak self] list in
            guard let self else { return }
            self.markPlacesKeyVerified()
            if list.isEmpty { self.snack = "No places found for \"\(q)\"" }
            else if list.count == 1 { apply(list[0]) }
            else { self.pick = PickList(title: title, options: list.map { p in PickOption(label: p.name, detail: p.address) { apply(p) } }) }
        })
    }
    public func flightsLink() -> String { Links.flightsSearch(event.title, Normalize.date(event.date) ?? event.date) }
    public func hotelsLink() -> String {
        let parts = lodging.address.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let place = parts.count >= 2 ? parts[parts.count - 2].trimmed : lodging.name
        return Links.hotelsSearch(lodging.type, place, Normalize.date(lodging.checkInDate) ?? "", Normalize.date(lodging.checkOutDate) ?? "")
    }

    // ---- the email Inbox ----
    func parseEmails(_ label: String, _ msgs: [EmailMessage], _ limit: Int, _ log: inout [String], noun: String = "travel-looking emails", limitHint: String = "",
                     read: inout [(EmailMessage, String)], keepAll: Bool = false) async -> ([Draft], Bool) {
        let useAi = claudeKey.isNotBlank
        let claude = ClaudeClient(transport, apiKey: claudeKey, model: claudeModel)
        var ok = false, found: [Draft] = [], skipped = 0, unknown = 0, notRead: [String] = []
        for m in msgs {
            let res = EmailParsers.parse(m)
            var drafts = res.drafts
            let outcome: String
            if res.unrecognized {
                if useAi {
                    do { drafts = CostFill.fill(try await claude.parse(m), m); ok = true } catch { log.append("  AI parse failed for \"\(m.subject.take(40))\": \(error.localizedDescription)"); drafts = [] }
                    outcome = "Claude: \(drafts.count) row(s)"
                } else if keepAll {
                    drafts = CostFill.fill([Fallback.draft(m)], m); unknown += 1
                    notRead.append("\(m.subject.take(60).ifBlank("(no subject)")) -- \(m.from) (added as-is: check it)"); outcome = "not recognized: added from its subject"
                } else { unknown += 1; notRead.append("\(m.subject.take(60).ifBlank("(no subject)")) -- \(m.from)"); outcome = "not recognized (no Claude key)" }
            } else if let r = res.skipReason { skipped += 1; outcome = "skipped: \(r)" }
            else { outcome = "\(res.parser): \(drafts.count) row(s)" }
            read.append((m, outcome)); found += drafts
        }
        log.append("\(label): \(msgs.count) \(noun)" + (msgs.count >= limit ? " (hit the \(limit)-email limit\(limitHint))" : "") + ", \(found.count) rows found" +
                   (skipped > 0 ? ", \(skipped) skipped (cancellations/marketing)" : "") +
                   (unknown > 0 ? (keepAll ? ", \(unknown) not recognized (added from their subject: check them)" : ", \(unknown) unrecognized (add a Claude key for these)") : ""))
        for n in notRead.prefix(15) { log.append("  Not read: \(n)") }
        if notRead.count > 15 { log.append("  …and \(notRead.count - 15) more (see the debug log)") }
        return (found, ok)
    }
    func showResults(_ log: [String], _ found: [Draft], _ ai: Bool, trip: PlannerTrip? = nil) {
        if ai { markClaudeKeyVerified() }
        let already = store.imported()
        scanLog = log
        var seen = Set<String>()
        let merged = SameShow.merge(found.filter { seen.insert($0.key()).inserted })
        func day(_ d: Draft) -> String { switch d { case .event(let r, _, _, _): r.date; case .lodging(let r, _, _, _): r.checkInDate } }
        inbox = merged.stableSorted { day($0) < day($1) }.enumerated().map { i, d in
            let problems: [String] = { switch d { case .event(let r, _, _, _): r.problems(); case .lodging(let r, _, _, _): r.problems() } }()
            let done = already.contains(d.key())
            return InboxItem(id: i, draft: d, selected: !done && problems.isEmpty, already: done, problems: problems, trip: trip)
        }
        snack = inbox.isEmpty ? "No new bookings found" : "Found \(inbox.count) rows at \(stamp())"
    }
    public func savedTripSearch(_ trip: PlannerTrip) -> TripMailSearch? { store.tripMailSearch(trip.sheetId) }
    public func loadFolders(_ accountId: String) {
        guard let acc = accounts.first(where: { $0.id == accountId }) else { snack = "Pick an email account first"; return }
        task("Loading folders…", { acc.oauth ? try await self.outlook(acc).listFolders() : try await self.imapRetry(acc) { try await self.imap.listFolders(acc) } }, { [weak self] list in
            guard let self else { return }
            self.mailFolders = list; self.mailFoldersAccount = acc.id
            self.snack = list.isEmpty ? "No folders found" : "\(list.count) folders in \(acc.label.ifBlank(acc.user))"
        })
    }
    public func searchTrip(_ trip: PlannerTrip, _ s0: TripMailSearch) {
        guard let acc = accounts.first(where: { $0.id == s0.accountId }) else { snack = "Pick an email account first"; return }
        if s0.folderId.isBlank { snack = "Pick a folder first"; return }
        var s = s0; s.everyEmail = true
        store.setTripMailSearch(trip.sheetId, s)
        task("Searching \(s.folderName) for \(trip.name)…", {
            var log: [String] = [], read: [(EmailMessage, String)] = []
            let msgs = acc.oauth ? try await self.outlook(acc).fetchFolder(s.folderId, keyword: s.keyword, everyEmail: s.everyEmail)
                : try await self.imapRetry(acc) { try await self.imap.fetchFolder(acc, s.folderId, keyword: s.keyword, everyEmail: s.everyEmail) }
            let (d, ai) = await self.parseEmails("\(acc.label.ifBlank(acc.user)) › \(s.folderName)", msgs, TripMailSearch.MAX_EMAILS, &log, noun: "emails",
                                                 limitHint: " -- add a keyword to narrow it", read: &read, keepAll: true)
            return (log, d, ai, read)
        }, { [weak self] r in self?.lastEmails = r.3; self?.showResults(r.0, r.1, r.2, trip: trip) })
    }
    public func scanInbox(entire: Bool = false) {
        let accs = accounts, depth = depth(entire)
        task(entire ? "Searching your entire mailbox\(accs.count == 1 ? "" : "es") -- this can take several minutes…" : "Scanning \(accs.count) mailbox\(accs.count == 1 ? "" : "es")…", {
            var log: [String] = [], found: [Draft] = [], ok = false, read: [(EmailMessage, String)] = []
            for acc in accs {
                do {
                    let msgs = try await self.fetchMail(acc, depth)
                    let (d, ai) = await self.parseEmails(acc.label.ifBlank(acc.user), msgs, depth.maxMessages, &log,
                                                         limitHint: " -- raise it in Planner settings or older ones are left out", read: &read)
                    found += d; if ai { ok = true }
                } catch { log.append("\(acc.label.ifBlank(acc.user)): \(error.localizedDescription)") }
            }
            return (log, found, ok, read)
        }, { [weak self] r in self?.lastEmails = r.3; self?.showResults(r.0, r.1, r.2) })
    }
    public func toggleItem(_ id: Int) { inbox = inbox.map { var x = $0; if x.id == id { x.selected.toggle() }; return x } }
    public func editItem(_ item: InboxItem) {
        switch item.draft {
        case .event(let r, _, _, _): formKind = Schema.isTravelType(r.type) || r.flightNo.isNotBlank ? .TRAVEL : .ACTIVITY; event = r
        case .lodging(let r, _, _, _): formKind = .LODGING; lodging = r
        }
        editingDraftKey = item.draft.key(); formProblems = item.problems; goToTab = 0
    }
    public func addSelected() {
        guard let client = sheetClient() else { return }
        let chosen = inbox.filter { $0.selected && !$0.already }
        var byTrip: [(PlannerTrip, [InboxItem])] = []
        for item in chosen {
            let date: String = { switch item.draft { case .event(let r, _, _, _): r.date; case .lodging(let r, _, _, _): r.checkInDate } }()
            guard let t = item.trip ?? tripForDate(date) ?? activeTrip else { continue }
            if let i = byTrip.firstIndex(where: { $0.0.sheetId == t.sheetId }) { byTrip[i].1.append(item) } else { byTrip.append((t, [item])) }
        }
        task("Adding \(chosen.count) rows…", {
            var out: [(PlannerTrip, Int, Int)] = []
            for (trip, items) in byTrip {
                let ev = items.compactMap { if case .event(let r, _, _, _) = $0.draft { return r.toCells() }; return nil }
                let lo = items.compactMap { if case .lodging(let r, _, _, _) = $0.draft { return r.toCells() }; return nil }
                var added = 0, dup = 0
                if !ev.isEmpty { let r = try await client.append(trip.sheetId, Schema.TAB_EVENTS, ev); added += r.appended; dup += r.skippedDuplicates }
                if !lo.isEmpty { let r = try await client.append(trip.sheetId, Schema.TAB_LODGING, lo); added += r.appended; dup += r.skippedDuplicates }
                out.append((trip, added, dup))
            }
            return out
        }, { [weak self] per in
            guard let self else { return }
            self.store.markImported(chosen.map { $0.draft.key() })
            let ids = Set(chosen.map { $0.id })
            self.inbox = self.inbox.map { var x = $0; if ids.contains(x.id) { x.already = true; x.selected = false }; return x }
            let dup = per.reduce(0) { $0 + $1.2 }
            self.snack = "Added " + per.map { "\($0.1) to \($0.0.name)" }.joined(separator: ", ") + " at \(self.stamp())" + (dup > 0 ? " (\(dup) were already there)" : "")
            self.tripHost?.hostSyncTravel()
        })
    }
    public func forgetImported() { store.clearImported(); snack = "Cleared the list of imported emails" }
}
