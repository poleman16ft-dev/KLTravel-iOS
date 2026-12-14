import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Ports of net/Geoapify.kt, net/Airports.kt and net/WikiPhoto.kt (Android 5.17.0 / 5.17.1).

/// Free alternative to Google. A Geoapify key goes in the same Maps key box: Geoapify keys are 32 hex
/// characters, Google keys start with AIza. Free plan: 3,000 credits a day, no card.
public enum Geoapify {
    static let KEY = Rx("^[0-9a-fA-F]{32}$")
    public static func isKey(_ k: String?) -> Bool { k.map { KEY.matches($0.trimmed) } ?? false }
    public static let SIGNUP_URL = "https://myprojects.geoapify.com/"
    static let UA = "KLTravel (iPhone)"

    public static func searchUrl(_ key: String, _ text: String, _ limit: Int) -> String {
        "https://api.geoapify.com/v1/geocode/search?text=\(WebLink.enc(text))&limit=\(limit)&format=json&apiKey=\(key)"
    }
    /// No traffic=approximated: it made a 2 hour drive read 3 h 23 m (5.17.1).
    public static func routeUrl(_ key: String, _ from: LatLng, _ to: LatLng, _ mode: TravelMode) -> String {
        let m: String
        switch mode.api { case "WALK": m = "walk"; case "TRANSIT": m = "approximated_transit"; default: m = "drive" }
        let w = String(format: "%.6f,%.6f|%.6f,%.6f", from.latitude, from.longitude, to.latitude, to.longitude)
        return "https://api.geoapify.com/v1/routing?waypoints=\(WebLink.enc(w))&mode=\(m)&apiKey=\(key)"
    }

    public struct Hit: Hashable, Sendable { public let name: String, address: String, lat: Double, lng: Double, id: String, category: String }

    public static func parseSearch(_ json: String) -> [Hit] {
        J.parse(json)["results"].array.compactMap { o in
            guard let lat = o["lat"].double, let lon = o["lon"].double else { return nil }
            return Hit(name: o["name"].string.ifBlank(o["address_line1"].string),
                       address: o["formatted"].string.removingSuffix(", United States of America"),
                       lat: lat, lng: lon, id: o["place_id"].string, category: o["category"].string)
        }
    }

    /// Routing answers GeoJSON: one feature, a MultiLineString of [lon, lat] points.
    public static func parseRoute(_ json: String) throws -> RouteResult {
        let f = J.parse(json)["features"][0]
        guard !f.isNull, let t = f["properties"]["time"].double else { throw KLError("No route found for this mode.") }
        var path: [LatLng] = []
        for line in f["geometry"]["coordinates"].array { for pt in line.array { if let x = pt[0].double, let y = pt[1].double { path.append(LatLng(y, x)) } } }
        return RouteResult(durationSec: Int64(t), staticDurationSec: nil, distanceMeters: Int(f["properties"]["distance"].double ?? 0),
                           path: path, start: path.first, end: path.last)
    }

    static func get(_ env: AppEnv, _ url: String) async throws -> String {
        let r = try await env.http.get(url, headers: ["User-Agent": UA])
        guard (200...299).contains(r.code) else { throw KLError(J.parse(r.body)["message"].str ?? "Geoapify error (HTTP \(r.code))") }
        return r.body
    }

    static let AIRPORT = Rx("airport|机场|機場|空港", ignoreCase: true)
    /// A bare "XXX airport" can match a town or a street, so airports are looked up as places and picked by name.
    public static func pickAirport(_ hits: [Hit]) -> Hit? {
        hits.first { AIRPORT.containsMatch(in: $0.name) || AIRPORT.containsMatch(in: $0.address) } ?? hits.first
    }
    public static func locate(_ env: AppEnv, _ key: String, _ text: String) async throws -> Hit? {
        if let a = Airports.inText(text) {
            return Hit(name: a.name, address: [a.city, a.country].filter { $0.isNotBlank }.joined(separator: ", "), lat: a.lat, lng: a.lng, id: "iata:\(a.code)", category: "airport")
        }
        if AIRPORT.containsMatch(in: text),
           let h = pickAirport(parseSearch(try await get(env, searchUrl(key, text, 8) + "&type=amenity"))) { return h }
        return parseSearch(try await get(env, searchUrl(key, text, 1))).first
    }
    public static func route(_ env: AppEnv, _ key: String, _ origin: Place, _ dest: Place, _ mode: TravelMode) async throws -> RouteResult {
        func point(_ p: Place) async throws -> LatLng {
            switch p {
            case .coord(let a, let b): return LatLng(a, b)
            case .address(let t):
                guard let h = try await locate(env, key, t) else { throw KLError("Couldn't find \"\(t)\" on the map.") }
                return LatLng(h.lat, h.lng)
            }
        }
        let a = try await point(origin), b = try await point(dest)
        return try parseRoute(try await get(env, routeUrl(key, a, b, mode)))
    }
}

/// Airport codes to exact coordinates, so routes to "DFW", "LAS airport" or "Taoyuan Airport (TPE)" never depend on a
/// geocoder's guess. The 4,009 airports with scheduled service and an IATA code, from OurAirports (public domain).
public enum Airports {
    public struct Airport: Hashable, Sendable { public let code: String, lat: Double, lng: Double, name: String, city: String, country: String }

    static let table: [String: Airport] = {
        guard let u = Bundle.module.url(forResource: "airports_iata", withExtension: "csv"),
              let text = try? String(contentsOf: u, encoding: .utf8) else { return [:] }
        var out: [String: Airport] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 6, let la = Double(f[1]), let lo = Double(f[2]) else { continue }
            out[f[0]] = Airport(code: f[0], lat: la, lng: lo, name: f[3], city: f[4], country: f[5])
        }
        return out
    }()

    public static var size: Int { table.count }
    public static func find(_ code: String) -> Airport? { table[code.trimmed.uppercased()] }

    static let WORD = Rx("airport|机场|機場|空港", ignoreCase: true)
    static let BARE = Rx("^\\s*\\(?([A-Z]{3})\\)?\\s*$")
    static let BEFORE = Rx("\\b([A-Za-z]{3})\\s+(?:international\\s+)?airport\\b", ignoreCase: true)
    static let CAPS = Rx("\\b([A-Z]{3})\\b")

    /// The airport a place's text names by its code, or nil when it doesn't name one.
    public static func inText(_ text: String) -> Airport? {
        if let m = BARE.find(text) { return find(m.group(1)) }
        guard WORD.containsMatch(in: text) else { return nil }
        if let a = BEFORE.findAll(text).lazy.compactMap({ find($0.group(1)) }).first { return a }
        return CAPS.findAll(text).lazy.compactMap { find($0.group(1)) }.first
    }
}

/// Free place photos from Wikipedia, used with a Geoapify key. Only well-known places have one.
public enum WikiPhoto {
    public static func url(_ name: String) -> String {
        "https://en.wikipedia.org/w/api.php?action=query&format=json&generator=search&gsrlimit=1&prop=pageimages&piprop=thumbnail&pithumbsize=900&gsrsearch=" + WebLink.enc(name)
    }
    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 && $0 != "the" })
    }
    /// The picture's address, only when the article title really is about this place (no wrong photos).
    public static func parse(_ json: String, _ name: String) -> String? {
        guard let page = J.parse(json)["query"]["pages"].object?.values.first else { return nil }
        let title = words(page["title"].string), n = words(name)
        if title.isEmpty || (!n.isSuperset(of: title) && !title.isSuperset(of: n)) { return nil }
        let src = page["thumbnail"]["source"].string
        return src.hasPrefix("https://") ? src : nil
    }
}
