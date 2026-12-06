import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Ports of net/Http.kt, planner/net/Http.kt and data/SheetRepository.kt.

public struct HttpResult: Sendable, Equatable { public let code: Int, body: String; public init(_ code: Int, _ body: String) { self.code = code; self.body = body } }

public struct NetworkException: Error, LocalizedError { public let message: String; public var errorDescription: String? { message } }

/// Everything that goes over the network goes through one of these, so tests can swap in a fake.
public protocol Transport: Sendable {
    func send(_ method: String, _ url: String, headers: [String: String], body: String?) async throws -> HttpResult
}
public extension Transport {
    func get(_ url: String, headers: [String: String] = [:]) async throws -> HttpResult { try await send("GET", url, headers: headers, body: nil) }
    /// net/Http.kt: the body, or an error for a non-2xx answer.
    func text(_ url: String, headers: [String: String] = [:]) async throws -> String {
        let r = try await get(url, headers: headers)
        guard (200...299).contains(r.code) else { throw KLError("HTTP \(r.code) from \(URL(string: url)?.host ?? "the server")") }
        return r.body
    }
}

public struct URLSessionTransport: Transport {
    public static let shared = URLSessionTransport()
    let session: URLSession
    public init(timeout: TimeInterval = 60) {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = timeout
        session = URLSession(configuration: c)
    }
    public func send(_ method: String, _ url: String, headers: [String: String], body: String?) async throws -> HttpResult {
        let host = URL(string: url)?.host ?? "the server"
        do {
            return try await NetRetry.run("\(method) \(host)", retryIf: { method == "GET" ? NetRetry.isBlip($0) : NetRetry.neverConnected($0) }) {
                try await once(method, url, headers, body)
            }
        } catch let e as URLError {
            throw NetworkException(message: NetRetry.explain(e, host: host))
        }
    }
    func once(_ method: String, _ url: String, _ headers: [String: String], _ body: String?) async throws -> HttpResult {
        guard let u = URL(string: url) else { throw KLError("Bad address: \(url)") }
        var r = URLRequest(url: u)
        r.httpMethod = method
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if let body { r.httpBody = Data(body.utf8) }
        let (data, resp) = try await session.data(for: r)
        return HttpResult((resp as? HTTPURLResponse)?.statusCode ?? 0, String(decoding: data, as: UTF8.self))
    }
}

public struct SyncResult: Sendable, Equatable { public let events: Int, hotels: Int, warnings: [String], changed: Bool }

public final class SheetRepository: @unchecked Sendable {
    let store: TravelStore, prefs: Prefs, http: Transport
    public init(store: TravelStore, prefs: Prefs, http: Transport = URLSessionTransport.shared) { self.store = store; self.prefs = prefs; self.http = http }

    static let DESKTOP_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"
    static let LODGING_TABS = ["Lodging", "Hotels"]

    public func sync(_ tripId: Int64? = nil) async -> Result<SyncResult, Error> {
        let id = tripId ?? prefs.activeTripId
        let r: Result<SyncResult, Error>
        do { r = .success(try await syncInner(id)) } catch { r = .failure(error) }
        if prefs.isShared(id) {
            switch r {
            case .success(let s): prefs.recordSharedSync(id, ok: true, changed: s.changed, offline: false, now: Self.nowMs())
            case .failure(let e): prefs.recordSharedSync(id, ok: false, changed: false, offline: NetRetry.neverConnected(e) || e is NetworkException, now: Self.nowMs())
            }
        }
        return r
    }
    public static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    func syncInner(_ tripId: Int64) async throws -> SyncResult {
        guard let trip = prefs.trips().first(where: { $0.id == tripId }) else { throw KLError("Pick or add a trip first.") }
        guard let id = SheetLinks.extractSheetId(trip.sheetUrl) else { throw KLError("Paste this trip's Google Sheets link first (Travel settings, or the trips screen).") }
        var warnings: [String] = []
        let gids = await discoverGids(id)
        let ef = try await fetchTab(id, "Events", gids["Events"])
        let events = try SheetParser.parseEvents(ef.rows, &warnings, approxRows: ef.viaGviz)
        var hotels: [HotelEntity] = []
        do {
            let lf = try await fetchLodging(id, gids)
            hotels = try SheetParser.parseHotels(lf.rows, &warnings, approxRows: lf.viaGviz)
        } catch { warnings.append("Lodging tab: \(error.localizedDescription)") }
        let newEvents = events.map { var e = $0; e.tripId = tripId; e.id = Trips.scopedId(tripId, $0.id); return e }
        let newHotels = hotels.map { var h = $0; h.tripId = tripId; h.id = Trips.scopedId(tripId, $0.id); return h }
        let changed = Trips.changed(store.events(tripId), newEvents, store.hotels(tripId), newHotels)
        store.replaceAll(tripId, events: newEvents, hotels: newHotels)
        prefs.setTripSynced(tripId, Self.nowMs())
        return SyncResult(events: events.count, hotels: hotels.count, warnings: warnings, changed: changed)
    }

    public func discoverGids(_ id: String) async -> [String: String] {
        guard let html = await getWithRetry("https://docs.google.com/spreadsheets/d/\(id)/edit") else { return [:] }
        return SheetLinks.parseGids(html)
    }

    func fetchLodging(_ id: String, _ gids: [String: String]) async throws -> (rows: [[String]], viaGviz: Bool) {
        if let t = SheetLinks.pickLodgingTab(gids) { return try await fetchTab(id, t, gids[t]) }
        for tab in Self.LODGING_TABS {
            guard let r = try? await fetchTab(id, tab, nil) else { continue }
            if (r.rows.first ?? []).contains(where: { $0.containsIgnoreCase("check") }) { return r }
        }
        throw KLError("No Lodging tab found (also looked for Hotels).")
    }

    /// Reads one tab by name without signing in (the trip sheet's "Group" tab). Nil when there's no such tab.
    public func publicTab(_ id: String, _ tab: String) async -> [[String]]? {
        guard let gid = await discoverGids(id)[tab] else { return nil }
        return await getWithRetry("https://docs.google.com/spreadsheets/d/\(id)/export?format=csv&gid=\(gid)", isValid: { !$0.trimmed.hasPrefix("<") }).map { Csv.parse($0) }
    }

    func fetchTab(_ id: String, _ tab: String, _ gid: String?) async throws -> (rows: [[String]], viaGviz: Bool) {
        if let gid, let t = await getWithRetry("https://docs.google.com/spreadsheets/d/\(id)/export?format=csv&gid=\(gid)", isValid: { !$0.trimmed.hasPrefix("<") }) {
            return (Csv.parse(t), false)
        }
        return (Csv.parse(try await get("https://docs.google.com/spreadsheets/d/\(id)/gviz/tq?tqx=out:csv&sheet=\(WebLink.enc(tab))")), true)
    }

    func getWithRetry(_ url: String, attempts: Int = 2, isValid: (String) -> Bool = { _ in true }) async -> String? {
        for a in 0..<attempts {
            if let t = try? await get(url), isValid(t) { return t }
            if a < attempts - 1 { try? await Task.sleep(nanoseconds: 500_000_000) }
        }
        return nil
    }

    func get(_ url: String) async throws -> String {
        let r = try await http.get(url, headers: url.hasSuffix("/edit") ? ["User-Agent": Self.DESKTOP_UA] : [:])
        if [401, 403, 404].contains(r.code) { throw KLError("Can't open the sheet (HTTP \(r.code)). Share it as \"Anyone with the link: Viewer\".") }
        if !(200...299).contains(r.code) { throw KLError("Sheet request failed (HTTP \(r.code)).") }
        if r.body.trimmed.hasPrefix("<") && url.contains("gviz") {
            throw KLError("Google returned a web page instead of data. Share the sheet as \"Anyone with the link: Viewer\".")
        }
        return r.body
    }
}
