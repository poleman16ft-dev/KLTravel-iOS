import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Ports of net/RoutesClient.kt, net/PlacePhotoClient.kt, net/TransportPhotoClient.kt (+ UserPhotos paths) and net/LoungeClient.kt.

/// What the network clients need from the app: settings, a folder for cached files, the bundle id for key restrictions.
public final class AppEnv: @unchecked Sendable {
    public let prefs: Prefs, store: TravelStore, http: Transport, filesDir: URL, bundleId: String
    /// A key baked into the build (Info.plist), used when none is typed in Settings.
    public let buildMapsKey: String?
    public init(prefs: Prefs, store: TravelStore, http: Transport = URLSessionTransport.shared, filesDir: URL, bundleId: String = "com.kl.travel", buildMapsKey: String? = nil) {
        self.prefs = prefs; self.store = store; self.http = http; self.filesDir = filesDir; self.bundleId = bundleId; self.buildMapsKey = buildMapsKey
    }
    public var mapsKey: String? { prefs.mapsKey.isNotBlank ? prefs.mapsKey : (buildMapsKey?.isNotBlank == true && !buildMapsKey!.hasPrefix("PASTE") ? buildMapsKey : nil) }
    public func dir(_ name: String) -> URL {
        let u = filesDir.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }
    /// Lets you lock the key to this app in Google Cloud (iOS apps restriction).
    func googleHeaders(_ key: String, mask: String?) -> [String: String] {
        var h = ["X-Goog-Api-Key": key, "X-Ios-Bundle-Identifier": bundleId, "Content-Type": "application/json"]
        if let mask { h["X-Goog-FieldMask"] = mask }
        return h
    }
    static func googleError(_ r: HttpResult, _ what: String) -> KLError {
        KLError(J.parse(r.body)["error"]["message"].str ?? "\(what) error (HTTP \(r.code))")
    }
    func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
}

public extension Transport {
    /// Raw bytes (photos). URLSessionTransport does a real download; fakes return the body's UTF-8.
    func bytes(_ url: String, headers: [String: String] = [:]) async throws -> (Int, Data) {
        if let t = self as? URLSessionTransport {
            var r = URLRequest(url: URL(string: url)!)
            for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
            let (d, resp) = try await t.session.data(for: r)
            return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
        }
        let r = try await get(url, headers: headers)
        return (r.code, Data(r.body.utf8))
    }
}

// MARK: Routes

public struct RouteResult: Hashable, Sendable {
    public let durationSec: Int64, staticDurationSec: Int64?, distanceMeters: Int, path: [LatLng], start: LatLng?, end: LatLng?
    public var trafficDelayMin: Int { staticDurationSec.map { max(0, Int((durationSec - $0) / 60)) } ?? 0 }
}

public final class RouteCache: @unchecked Sendable {
    public static let shared = RouteCache()
    public static let TTL_MS: Int64 = 10 * 60 * 1000
    private var map: [String: (Int64, RouteResult)] = [:], order: [String] = []
    private let lock = NSLock()
    static func p(_ p: Place) -> String {
        switch p { case .address(let t): "a:" + t.trimmed.lowercased(); case .coord(let a, let b): String(format: "c:%.3f,%.3f", a, b) }
    }
    public static func key(_ o: Place, _ d: Place, _ mode: TravelMode, _ live: Bool) -> String { "\(p(o))>\(p(d))|\(mode.api)|\(live)" }
    public func get(_ key: String, now: Int64 = SheetRepository.nowMs()) -> RouteResult? {
        lock.lock(); defer { lock.unlock() }
        guard let e = map[key], now - e.0 < Self.TTL_MS else { return nil }; return e.1
    }
    public func put(_ key: String, _ r: RouteResult, now: Int64 = SheetRepository.nowMs()) {
        lock.lock(); defer { lock.unlock() }
        if map[key] == nil { order.append(key) }
        map[key] = (now, r)
        if map.count > 40, let first = order.first { order.removeFirst(); map[first] = nil }
    }
    public func clear() { lock.lock(); map = [:]; order = []; lock.unlock() }
}

public enum RoutesClient {
    static let URL_ = "https://routes.googleapis.com/directions/v2:computeRoutes"
    static let MASK = "routes.duration,routes.staticDuration,routes.distanceMeters,routes.polyline.encodedPolyline,routes.legs.startLocation,routes.legs.endLocation"

    static func iso(_ d: Date) -> String { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f.string(from: d) }

    public static func compute(_ env: AppEnv, _ origin: Place, _ dest: Place, _ mode: TravelMode, eventStart: LocalDateTime?, now: Date = Date()) async throws -> RouteResult {
        let live = env.prefs.liveTraffic
        let ck = RouteCache.key(origin, dest, mode, live)
        if let c = RouteCache.shared.get(ck) { return c }
        guard let key = env.mapsKey else { throw KLError("No Maps key yet. Add a free Geoapify key or a Google key in Travel settings.") }
        if Geoapify.isKey(key) {
            let result = try await Geoapify.route(env, key.trimmed, origin, dest, mode)
            RouteCache.shared.put(ck, result)
            return result
        }
        try GoogleUsage.require(env.prefs, .ROUTES)
        var body: [String: Any] = ["origin": placeJson(origin), "destination": placeJson(dest), "travelMode": mode.api, "units": "IMPERIAL"]
        if mode.api == "DRIVE" && !live { body["routingPreference"] = "TRAFFIC_UNAWARE" }
        else if mode.api == "DRIVE" {
            body["routingPreference"] = "TRAFFIC_AWARE"
            let est = eventStart?.toDate().addingTimeInterval(-45 * 60)
            body["departureTime"] = iso(est.flatMap { $0 > now.addingTimeInterval(120) ? $0 : nil } ?? now.addingTimeInterval(30))
        } else if mode == .TRANSIT, let s = eventStart {
            let arr = s.toDate(); if arr > now.addingTimeInterval(300) { body["arrivalTime"] = iso(arr) }
        }
        let r = try await env.http.send("POST", URL_, headers: env.googleHeaders(key, mask: MASK), body: env.json(body))
        guard (200...299).contains(r.code) else { throw AppEnv.googleError(r, "Routes API") }
        let result = try parse(r.body)
        RouteCache.shared.put(ck, result)
        return result
    }

    public static func parse(_ text: String) throws -> RouteResult {
        let rt = J.parse(text)["routes"][0]
        if rt.isNull { throw KLError("No route found for this mode.") }
        func sec(_ s: String) -> Int64? { Double(s.removingSuffix("s")).map { Int64($0) } }
        guard let d = sec(rt["duration"].string) else { throw KLError("No duration in response") }
        let leg = rt["legs"][0]
        func ll(_ o: J) -> LatLng? { guard let a = o["latLng"]["latitude"].double, let b = o["latLng"]["longitude"].double else { return nil }; return LatLng(a, b) }
        return RouteResult(durationSec: d, staticDurationSec: sec(rt["staticDuration"].string), distanceMeters: rt["distanceMeters"].int ?? 0,
                           path: Polyline.decode(rt["polyline"]["encodedPolyline"].string), start: ll(leg["startLocation"]), end: ll(leg["endLocation"]))
    }

    static func placeJson(_ p: Place) -> [String: Any] {
        switch p {
        case .address(let t): ["address": t]
        case .coord(let a, let b): ["location": ["latLng": ["latitude": a, "longitude": b]]]
        }
    }
}

// MARK: Place photos (Places API New)

public struct PlacePhoto: Hashable, Sendable { public let file: URL, credit: String? }

public enum PlacePhotoClient {
    static let SEARCH = "https://places.googleapis.com/v1/places:searchText"
    static let MAX_CANDIDATES = 5

    static func parseSearch(_ json: String) -> (String, String?)? {
        for p in J.parse(json)["places"].array {
            let ph = p["photos"][0]
            let name = ph["name"].string
            if name.isBlank { continue }
            let credit = ph["authorAttributions"][0]["displayName"].string
            return (name, credit.isBlank ? nil : credit)
        }
        return nil
    }
    static func parsePhotoUri(_ json: String) -> String? { let u = J.parse(json)["photoUri"].string; return u.hasPrefix("https://") ? u : nil }
    public static func cacheName(_ name: String, _ address: String) -> String {
        SHA1.hex(Array("\(name.trimmed.lowercased())|\(address.trimmed.lowercased())".utf8)).take(24)
    }
    public static func cached(_ env: AppEnv, _ name: String, _ address: String) -> PlacePhoto? {
        let base = cacheName(name, address), d = env.dir("hotel_photos")
        let img = d.appendingPathComponent("\(base).jpg")
        guard let a = try? FileManager.default.attributesOfItem(atPath: img.path), (a[.size] as? NSNumber)?.intValue ?? 0 > 0 else { return nil }
        let credit = (try? String(contentsOf: d.appendingPathComponent("\(base).credit"), encoding: .utf8))?.trimmed
        return PlacePhoto(file: img, credit: credit?.isBlank == false ? credit : nil)
    }
    public static func fetch(_ env: AppEnv, _ name: String, _ address: String) async throws -> PlacePhoto? {
        if let c = cached(env, name, address) { return c }
        guard let key = env.mapsKey else { throw KLError("Add your Maps key in Travel settings to see photos.") }
        if Geoapify.isKey(key) {
            let w = try await env.http.get(WikiPhoto.url(name), headers: ["User-Agent": Geoapify.UA])
            guard (200...299).contains(w.code), let src = WikiPhoto.parse(w.body, name) else { return nil }
            return try await save(env, name, address, src, "Wikipedia")
        }
        var seen = Set<String>()
        let query = [name, address].filter { $0.isNotBlank && seen.insert($0).inserted }.joined(separator: ", ")
        try GoogleUsage.require(env.prefs, .PLACES)
        let s = try await env.http.send("POST", SEARCH, headers: env.googleHeaders(key, mask: "places.photos"), body: env.json(["textQuery": query, "maxResultCount": MAX_CANDIDATES]))
        guard (200...299).contains(s.code) else { throw AppEnv.googleError(s, "Places API") }
        guard let found = parseSearch(s.body) else { return nil }
        try GoogleUsage.require(env.prefs, .PLACES)
        var h = env.googleHeaders(key, mask: nil); h["Content-Type"] = nil
        let m = try await env.http.get("https://places.googleapis.com/v1/\(found.0)/media?maxWidthPx=900&skipHttpRedirect=true", headers: h)
        guard (200...299).contains(m.code) else { throw AppEnv.googleError(m, "Places API") }
        guard let uri = parsePhotoUri(m.body) else { return nil }
        return try await save(env, name, address, uri, found.1)
    }
    static func save(_ env: AppEnv, _ name: String, _ address: String, _ uri: String, _ credit: String?) async throws -> PlacePhoto {
        let (code, data) = try await env.http.bytes(uri, headers: ["User-Agent": Geoapify.UA])   // Wikimedia refuses blank agents
        guard (200...299).contains(code) else { throw KLError("Photo download failed (HTTP \(code)).") }
        let base = cacheName(name, address), d = env.dir("hotel_photos")
        try data.write(to: d.appendingPathComponent("\(base).jpg"), options: .atomic)
        if let c = credit { try? c.write(to: d.appendingPathComponent("\(base).credit"), atomically: true, encoding: .utf8) }
        return PlacePhoto(file: d.appendingPathComponent("\(base).jpg"), credit: credit)
    }
}

// MARK: Transport photos (Wikimedia Commons)

public struct TransportPhoto: Hashable, Sendable { public let file: URL, label: String, credit: String, pageUrl: String? }

public enum TransportPhotoClient {
    static let API = "https://commons.wikimedia.org/w/api.php"
    static let UA = "KLTravel/5.15 (iPhone trip app)"
    static let NEGATIVE_MS: Double = 3 * 24 * 3600

    /// URLEncoder.encode (spaces as "+").
    static func formEnc(_ s: String) -> String { WebLink.enc(s).replacingOccurrences(of: "%20", with: "+") }
    public static func searchUrl(_ query: String) -> String {
        API + "?action=query&format=json&generator=search&gsrnamespace=6&gsrlimit=15&gsrsearch=" + formEnc("\(query) filetype:bitmap") +
            "&prop=imageinfo&iiprop=" + formEnc("url|size|mime|extmetadata") + "&iiextmetadatafilter=" + formEnc("Artist|LicenseShortName") + "&iiurlwidth=1000"
    }
    public static func cacheName(_ key: String) -> String { SHA1.hex(Array(key.trimmed.lowercased().utf8)).take(24) }

    public static func cached(_ env: AppEnv, _ key: String) -> TransportPhoto? {
        let d = env.dir("transport_photos"), base = cacheName(key)
        let img = d.appendingPathComponent("\(base).jpg")
        guard FileManager.default.fileExists(atPath: img.path), let meta = try? String(contentsOf: d.appendingPathComponent("\(base).meta"), encoding: .utf8) else { return nil }
        let j = J.parse(meta); let url = j["url"].string
        return TransportPhoto(file: img, label: j["label"].string, credit: j["credit"].string, pageUrl: url.hasPrefix("https://") ? url : nil)
    }

    public static func fetch(_ env: AppEnv, _ plan: TransportImages.Plan) async throws -> TransportPhoto? {
        if let c = cached(env, plan.key) { return c }
        let d = env.dir("transport_photos"), none = d.appendingPathComponent(cacheName(plan.key) + ".none")
        if let a = try? FileManager.default.attributesOfItem(atPath: none.path), let m = a[.modificationDate] as? Date, Date().timeIntervalSince(m) < NEGATIVE_MS { return nil }
        for step in plan.steps {
            let r = try await env.http.get(searchUrl(step.query), headers: ["User-Agent": UA])
            guard (200...299).contains(r.code) else { throw KLError("Photo search failed (HTTP \(r.code)).") }
            guard let c = TransportImages.pick(TransportImages.parseResults(r.body), step) else { continue }
            let (code, data) = try await env.http.bytes(c.thumbUrl, headers: ["User-Agent": UA])
            guard (200...299).contains(code), !data.isEmpty else { continue }
            let base = cacheName(plan.key)
            try data.write(to: d.appendingPathComponent("\(base).jpg"), options: .atomic)
            try env.json(["label": step.label, "credit": TransportImages.credit(c), "url": c.pageUrl ?? ""]).write(to: d.appendingPathComponent("\(base).meta"), atomically: true, encoding: .utf8)
            try? FileManager.default.removeItem(at: none)
            return cached(env, plan.key)
        }
        try? "\(SheetRepository.nowMs())".write(to: none, atomically: true, encoding: .utf8)
        return nil
    }
}

/// Photos you pick yourself: one per trip item, and one for "my vehicle".
public enum UserPhotos {
    public static let MAX_PX = 1400
    public static func itemFile(_ env: AppEnv, _ itemId: String) -> URL { env.dir("user_photos").appendingPathComponent("item_" + TransportPhotoClient.cacheName(itemId) + ".jpg") }
    public static func vehicleFile(_ env: AppEnv) -> URL { env.dir("user_photos").appendingPathComponent("my_vehicle.jpg") }
    public static func has(_ f: URL) -> Bool { ((try? FileManager.default.attributesOfItem(atPath: f.path))?[.size] as? NSNumber)?.intValue ?? 0 > 0 }
}

// MARK: Lounges

public struct Lounge: Hashable, Codable, Sendable { public let id: String, name: String, address: String, lat: Double, lng: Double, mapsUri: String? }
public struct AirportLounges: Hashable, Codable, Sendable { public let code: String, centerLat: Double, centerLng: Double, lounges: [Lounge], fetchedAt: Int64 }

public enum LoungeClient {
    public static let GEOAPIFY_NO_LOUNGES = "Geoapify has no lounge list. Use Search lounges in Google Maps."
    public static func mapsSearchUrl(_ code: String) -> String { "https://www.google.com/maps/search/?api=1&query=" + WebLink.enc("airport lounge \(code)") }
    static let SEARCH = "https://places.googleapis.com/v1/places:searchText"
    static let FRESH_MS: Int64 = 30 * 24 * 3600 * 1000
    static let RADIUS_M = 4000.0
    static let LOUNGE_NAME = Rx("lounge|club|centurion|priority pass|plaza premium|escape|the wing|infinity|mabuhay|suite|salon|sala vip|vip room", ignoreCase: true)
    static let CODE_IN_PARENS = Rx("\\(([A-Z]{3})\\)")

    public static func airportCodes(_ location: String, _ title: String) -> [String] {
        var out: [String] = []
        func add(_ s: String) { if !out.contains(s) { out.append(s) } }
        if let m = CODE_IN_PARENS.find(location) { add(m.group(1)) }
        if let r = Layovers.route(title) { add(r.0); add(r.1) }
        return out
    }
    public static func distanceM(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let r = 6371000.0, rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLng = (lng2 - lng1) * rad
        let a = pow(sin(dLat / 2), 2) + cos(lat1 * rad) * cos(lat2 * rad) * pow(sin(dLng / 2), 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }
    public static func parsePlaces(_ json: String) -> [Lounge] {
        J.parse(json)["places"].array.compactMap { o in
            guard let lat = o["location"]["latitude"].double, let lng = o["location"]["longitude"].double else { return nil }
            let name = o["displayName"]["text"].string; if name.isBlank { return nil }
            let uri = o["googleMapsUri"].string
            return Lounge(id: o["id"].string, name: name, address: o["formattedAddress"].string, lat: lat, lng: lng, mapsUri: uri.isBlank ? nil : uri)
        }
    }
    public static func filterLounges(_ all: [Lounge], _ cLat: Double, _ cLng: Double) -> [Lounge] {
        var seen = Set<String>()
        return all.filter { LOUNGE_NAME.containsMatch(in: $0.name) && distanceM(cLat, cLng, $0.lat, $0.lng) <= RADIUS_M }
            .filter { seen.insert($0.id.ifBlank($0.name)).inserted }
            .stableSorted { distanceM(cLat, cLng, $0.lat, $0.lng) < distanceM(cLat, cLng, $1.lat, $1.lng) }
    }
    public static func cached(_ prefs: Prefs, _ code: String) -> AirportLounges? {
        prefs.getStr("lounges_\(code)").flatMap { try? JSONDecoder().decode(AirportLounges.self, from: Data($0.utf8)) }
    }
    public static func load(_ env: AppEnv, _ code: String, addressHint: String, force: Bool = false) async throws -> AirportLounges {
        let old = cached(env.prefs, code)
        if !force, let o = old, SheetRepository.nowMs() - o.fetchedAt < FRESH_MS { return o }
        do {
            guard let key = env.mapsKey else { throw KLError("Add your Google Maps key in Travel settings to see lounges.") }
            if Geoapify.isKey(key) { throw KLError(GEOAPIFY_NO_LOUNGES) }
            let hint = addressHint.substringBefore(",").trimmed
            let airportName = hint.containsIgnoreCase("airport") ? hint : "\(code) airport"
            guard let airport = parsePlaces(try await post(env, key, "places.location,places.displayName", ["textQuery": "\(airportName) (\(code))", "maxResultCount": 1])).first else {
                throw KLError("Couldn't locate airport \(code).")
            }
            let body: [String: Any] = ["textQuery": "airport lounge", "maxResultCount": 20,
                                       "locationBias": ["circle": ["center": ["latitude": airport.lat, "longitude": airport.lng], "radius": RADIUS_M]]]
            let found = filterLounges(parsePlaces(try await post(env, key, "places.id,places.displayName,places.formattedAddress,places.location,places.googleMapsUri", body)), airport.lat, airport.lng)
            let r = AirportLounges(code: code, centerLat: airport.lat, centerLng: airport.lng, lounges: found, fetchedAt: SheetRepository.nowMs())
            if let d = try? JSONEncoder().encode(r) { env.prefs.putStr("lounges_\(code)", String(decoding: d, as: UTF8.self)) }
            return r
        } catch { if let old { return old }; throw error }
    }
    static func post(_ env: AppEnv, _ key: String, _ mask: String, _ body: [String: Any]) async throws -> String {
        try GoogleUsage.require(env.prefs, .PLACES)
        let r = try await env.http.send("POST", SEARCH, headers: env.googleHeaders(key, mask: mask), body: env.json(body))
        guard (200...299).contains(r.code) else { throw AppEnv.googleError(r, "Places API") }
        return r.body
    }
}
