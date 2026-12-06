import Foundation

// Ports of net/FlightClient.kt, net/WeatherClient.kt and net/CurrencyClient.kt.

/// org.json-style access to parsed JSON.
public struct J: @unchecked Sendable {
    public let v: Any?
    public init(_ v: Any?) { self.v = v is NSNull ? nil : v }
    public static func parse(_ s: String) -> J { J(try? JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed])) }
    public subscript(_ k: String) -> J { J((v as? [String: Any])?[k]) }
    public subscript(_ i: Int) -> J { let a = v as? [Any]; return J(a != nil && i >= 0 && i < a!.count ? a![i] : nil) }
    public var isNull: Bool { v == nil }
    public var array: [J] { (v as? [Any])?.map { J($0) } ?? [] }
    public var object: [String: J]? { (v as? [String: Any])?.mapValues { J($0) } }
    public var keys: [String] { (v as? [String: Any]).map { Array($0.keys) } ?? [] }
    /// optString: "" when missing; numbers as text.
    public var string: String {
        switch v { case let s as String: return s; case let n as NSNumber: return n.stringValue; default: return "" }
    }
    public var str: String? { isNull ? nil : string }
    public var double: Double? { switch v { case let n as NSNumber: return n.doubleValue; case let s as String: return Double(s); default: return nil } }
    public var int: Int? { switch v { case let n as NSNumber: return n.intValue; case let s as String: return Int(s); default: return nil } }
    public var bool: Bool? { (v as? NSNumber)?.boolValue }
}

// MARK: Flights

public struct FlightStatus: Hashable, Codable, Sendable {
    public var flight: String, status: String
    public var depAirport: String?, arrAirport: String?, depTerminal: String?, depGate: String?, arrTerminal: String?, arrGate: String?
    public var depScheduled: String?, depEstimated: String?, arrScheduled: String?, arrEstimated: String?
    public var delayMin: Int?
    public var aircraft: String? = nil

    public var isCancelled: Bool { status.containsIgnoreCase("cancel") }
    public var isDelayed: Bool { (delayMin ?? 0) >= 15 || status.containsIgnoreCase("delay") }
    public func signature() -> String {
        [status, depTerminal, depGate, arrTerminal, arrGate, depEstimated, arrEstimated, delayMin.map(String.init)].map { $0 ?? "" }.joined(separator: "|")
    }
    public func headline() -> String { status.capitalizedFirst + ((delayMin ?? 0) > 0 ? " · +\(delayMin!) min" : "") }
    public func detailLine() -> String {
        var l: [String] = []
        if depTerminal != nil || depGate != nil { l.append("Depart T\(depTerminal ?? "-") Gate \(depGate ?? "-")") }
        if let e = depEstimated, e != depScheduled { l.append("Now departs \(e) (was \(depScheduled ?? "null"))") }
        if let e = arrEstimated, e != arrScheduled { l.append("Arrives \(e)") }
        if arrTerminal != nil || arrGate != nil { l.append("Arrive T\(arrTerminal ?? "-") Gate \(arrGate ?? "-")") }
        return l.joined(separator: " · ")
    }
}

public enum FlightClient {
    public static func fetch(_ prefs: Prefs, _ flightNumber: String, _ date: LocalDate, http: Transport = URLSessionTransport.shared) async throws -> FlightStatus? {
        if prefs.flightKey.isBlank { throw KLError("Add a flight API key in Travel settings.") }
        if prefs.flightCallsThisMonth >= prefs.flightMonthlyCap {
            throw KLError("Monthly flight-lookup limit reached (\(prefs.flightMonthlyCap)). Raise it in Travel settings if your plan allows.")
        }
        let fn = flightNumber.replacingOccurrences(of: " ", with: "").uppercased()
        prefs.countFlightCall()
        return prefs.flightProvider == "aviationstack" ? try await aviationStack(http, prefs.flightKey, fn, date) : try await aeroDataBox(http, prefs.flightKey, fn, date)
    }

    static func get(_ http: Transport, _ url: String, _ headers: [String: String] = [:]) async throws -> String {
        let r = try await http.get(url, headers: headers)
        if r.code == 204 { return "[]" }
        if r.code == 401 || r.code == 403 { throw KLError("Flight API rejected the key (HTTP \(r.code)).") }
        if r.code == 429 { throw KLError("Flight API rate limit hit (HTTP 429).") }
        if !(200...299).contains(r.code) { throw KLError("Flight API error (HTTP \(r.code)).") }
        return r.body
    }

    static func aeroDataBox(_ http: Transport, _ key: String, _ fn: String, _ date: LocalDate) async throws -> FlightStatus? {
        let text = try await get(http, "https://aerodatabox.p.rapidapi.com/flights/number/\(WebLink.enc(fn))/\(date)?dateLocalRole=Departure",
                                 ["X-RapidAPI-Key": key, "X-RapidAPI-Host": "aerodatabox.p.rapidapi.com"])
        return parseAeroDataBox(text, fn)
    }

    static func utcMinute(_ s: String) -> Int? {
        // "2027-02-20 10:05Z" or "2027-02-20 10:05+08:00"
        guard let dt = LocalDateTime.parse(s.utf16Sub(0, 10) + "T" + s.utf16Sub(11, 16)) else { return nil }
        let rest = s.utf16Sub(16)
        if rest == "Z" || rest.isEmpty { return dt.epochMinute }
        guard let m = Rx("^([+-])(\\d{2}):?(\\d{2})$").find(rest) else { return nil }
        let off = (Int(m.group(2))! * 60 + Int(m.group(3))!) * (m.group(1) == "-" ? -1 : 1)
        return dt.epochMinute - off
    }

    public static func parseAeroDataBox(_ text: String, _ fn: String) -> FlightStatus? {
        let f = J.parse(text)[0]
        if f.isNull { return nil }
        let dep = f["departure"], arr = f["arrival"]
        func hm(_ o: J, _ k: String) -> String? { let s = o[k]["local"].string; return s.utf16Length >= 16 ? s.utf16Sub(11, 16) : nil }
        func s(_ o: J, _ k: String) -> String? { let x = o[k].string; return x.isBlank ? nil : x }
        var delay: Int? = nil
        if let a = utcMinute(dep["scheduledTime"]["utc"].string) {
            let rv = dep["revisedTime"].isNull ? dep["predictedTime"] : dep["revisedTime"]
            if let r = utcMinute(rv["utc"].string) { delay = r - a }
        }
        let model = f["aircraft"]["model"].string
        return FlightStatus(flight: fn, status: f["status"].str ?? "Unknown",
                            depAirport: s(dep["airport"], "iata"), arrAirport: s(arr["airport"], "iata"),
                            depTerminal: s(dep, "terminal"), depGate: s(dep, "gate"), arrTerminal: s(arr, "terminal"), arrGate: s(arr, "gate"),
                            depScheduled: hm(dep, "scheduledTime"), depEstimated: hm(dep, "revisedTime") ?? hm(dep, "predictedTime"),
                            arrScheduled: hm(arr, "scheduledTime"), arrEstimated: hm(arr, "revisedTime") ?? hm(arr, "predictedTime"),
                            delayMin: delay, aircraft: model.isBlank || model == "null" ? nil : model)
    }

    static func aviationStack(_ http: Transport, _ key: String, _ fn: String, _ date: LocalDate) async throws -> FlightStatus? {
        let text = try await get(http, "https://api.aviationstack.com/v1/flights?access_key=\(WebLink.enc(key))&flight_iata=\(WebLink.enc(fn))")
        return try parseAviationStack(text, fn, date)
    }

    public static func parseAviationStack(_ text: String, _ fn: String, _ date: LocalDate) throws -> FlightStatus? {
        let root = J.parse(text)
        if !root["error"].isNull { throw KLError(root["error"]["message"].str ?? "aviationstack error") }
        guard let f = root["data"].array.first(where: { $0["flight_date"].string == date.description }) else { return nil }
        let dep = f["departure"], arr = f["arrival"]
        func hm(_ o: J, _ k: String) -> String? { let s = o[k].string; return s.utf16Length >= 16 && s != "null" ? s.utf16Sub(11, 16) : nil }
        func s(_ o: J, _ k: String) -> String? { let x = o[k].string; return x.isBlank || x == "null" ? nil : x }
        return FlightStatus(flight: fn, status: f["flight_status"].str ?? "unknown", depAirport: s(dep, "iata"), arrAirport: s(arr, "iata"),
                            depTerminal: s(dep, "terminal"), depGate: s(dep, "gate"), arrTerminal: s(arr, "terminal"), arrGate: s(arr, "gate"),
                            depScheduled: hm(dep, "scheduled"), depEstimated: hm(dep, "estimated"), arrScheduled: hm(arr, "scheduled"),
                            arrEstimated: hm(arr, "estimated"), delayMin: dep["delay"].int, aircraft: s(f["aircraft"], "iata") ?? s(f["aircraft"], "icao"))
    }
}

// MARK: Weather (Open-Meteo)

public struct DayWeather: Hashable, Codable, Sendable {
    public let date: LocalDate, place: String, hiC: Double, loC: Double, code: Int, rainPct: Int?, rainMm: Double?
    /// "forecast" | "last year" | "actual"
    public let source: String
    public var hiF: Double { hiC * 9 / 5 + 32 }
    public var loF: Double { loC * 9 / 5 + 32 }
    public var text: String { WeatherClient.describe(code) }
    public func short() -> String {
        "\(Int(hiF.rounded(.toNearestOrAwayFromZero)))°/\(Int(loF.rounded(.toNearestOrAwayFromZero)))°F" + ((rainPct ?? 0) >= 30 ? " · rain \(rainPct!)%" : "")
    }
}

public enum WeatherClient {
    public static func planDays(_ items: [TripItem]) -> [(LocalDate, String)] {
        var out: [(LocalDate, String)] = [], prev: String? = nil
        let byDay = Dictionary(grouping: items, by: { $0.date })
        for d in byDay.keys.sorted() {
            let list = byDay[d]!
            var counts: [String: Int] = [:], order: [String] = []
            for i in list where i.kind == .EVENT && i.location.isNotBlank {
                let k = i.location.trimmed; if counts[k] == nil { order.append(k) }; counts[k, default: 0] += 1
            }
            var own: String? = nil, best = 0
            for k in order where counts[k]! > best { own = k; best = counts[k]! }
            let place = own ?? (list.contains { $0.isFlight } ? nil : prev)
            if let place { out.append((d, place)); prev = place } else { prev = nil }
        }
        return out
    }

    public static func describe(_ code: Int) -> String {
        switch code {
        case 0: "Clear"; case 1: "Mostly clear"; case 2: "Partly cloudy"; case 3: "Overcast"
        case 45, 48: "Fog"
        case 51, 53, 55, 56, 57: "Drizzle"
        case 61, 63, 65, 66, 67: "Rain"
        case 71, 73, 75, 77: "Snow"
        case 80, 81, 82: "Rain showers"
        case 85, 86: "Snow showers"
        case 95: "Thunderstorm"; case 96, 99: "Thunderstorm, hail"
        default: "Mixed"
        }
    }

    static func geocode(_ prefs: Prefs, _ http: Transport, _ place: String, _ country: String?) async throws -> (Double, Double)? {
        let key = "geo_\(place.lowercased())_\(country?.lowercased() ?? "null")"
        if let c = prefs.getStr(key)?.split(separator: ","), c.count == 2, let a = Double(c[0]), let b = Double(c[1]) { return (a, b) }
        let r = J.parse(try await http.text("https://geocoding-api.open-meteo.com/v1/search?name=\(WebLink.enc(place))&count=10&language=en&format=json"))["results"]
        guard let o = r.array.first(where: { country == nil || $0["country"].string.equalsIgnoreCase(country!) }),
              let lat = o["latitude"].double, let lng = o["longitude"].double else { return nil }
        prefs.putStr(key, "\(lat),\(lng)")
        return (lat, lng)
    }

    struct Raw { let hi: Double, lo: Double, code: Int, rainPct: Int?, rainMm: Double? }

    static func fetchDaily(_ http: Transport, _ url: String, _ rainKey: String) async throws -> [LocalDate: Raw] {
        let d = J.parse(try await http.text(url))["daily"]
        var out: [LocalDate: Raw] = [:]
        for (i, t) in d["time"].array.enumerated() {
            guard let hi = d["temperature_2m_max"][i].double, let lo = d["temperature_2m_min"][i].double, let day = LocalDate.parse(t.string) else { continue }
            let r = d[rainKey][i].double
            out[day] = Raw(hi: hi, lo: lo, code: d["weather_code"][i].int ?? -1,
                           rainPct: rainKey == "precipitation_probability_max" ? r.map { Int($0) } : nil,
                           rainMm: rainKey == "precipitation_sum" ? r : nil)
        }
        return out
    }

    public static func load(_ prefs: Prefs, _ days: [(LocalDate, String)], country: String?, today: LocalDate = .now(),
                            http: Transport = URLSessionTransport.shared) async throws -> [DayWeather] {
        var result: [DayWeather] = []
        var order: [String] = [], byPlace: [String: [LocalDate]] = [:]
        for (d, p) in days { if byPlace[p] == nil { order.append(p) }; byPlace[p, default: []].append(d) }
        for place in order {
            let list = byPlace[place]!
            guard let (lat, lng) = try await geocode(prefs, http, place, country) else { continue }
            let base = "latitude=\(lat)&longitude=\(lng)&timezone=auto"
            let fc = list.filter { $0 >= today && $0 <= today.plusDays(15) }
            let past = list.filter { $0 < today && $0 <= today.minusDays(6) }
            let far = list.filter { $0 > today.plusDays(15) }
            if !fc.isEmpty {
                let m = try await fetchDaily(http, "https://api.open-meteo.com/v1/forecast?\(base)&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max&start_date=\(fc.min()!)&end_date=\(fc.max()!)", "precipitation_probability_max")
                for d in fc { if let r = m[d] { result.append(DayWeather(date: d, place: place, hiC: r.hi, loC: r.lo, code: r.code, rainPct: r.rainPct, rainMm: nil, source: "forecast")) } }
            }
            if !past.isEmpty {
                let m = try await fetchDaily(http, "https://archive-api.open-meteo.com/v1/archive?\(base)&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum&start_date=\(past.min()!)&end_date=\(past.max()!)", "precipitation_sum")
                for d in past { if let r = m[d] { result.append(DayWeather(date: d, place: place, hiC: r.hi, loC: r.lo, code: r.code, rainPct: nil, rainMm: r.rainMm, source: "actual")) } }
            }
            if !far.isEmpty {
                let ly = far.map { ($0, $0.plusYears(-1)) }
                let m = try await fetchDaily(http, "https://archive-api.open-meteo.com/v1/archive?\(base)&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum&start_date=\(ly.map { $0.1 }.min()!)&end_date=\(ly.map { $0.1 }.max()!)", "precipitation_sum")
                for (d, last) in ly { if let r = m[last] { result.append(DayWeather(date: d, place: place, hiC: r.hi, loC: r.lo, code: r.code, rainPct: nil, rainMm: r.rainMm, source: "last year")) } }
            }
        }
        return result.stableSorted { $0.date < $1.date }
    }
}

// MARK: Currency (Frankfurter, then open.er-api.com)

public struct FxRate: Hashable, Sendable { public var from: String, to: String, rate: Double, date: String, fetchedAt: Int64, stale: Bool = false }

public enum CurrencyClient {
    static let FRESH_MS: Int64 = 6 * 60 * 60 * 1000
    public static func valid(_ code: String) -> Bool { code.count == 3 && code.allSatisfy { $0.isLetter } }
    static func now() -> Int64 { SheetRepository.nowMs() }

    public static func rate(_ prefs: Prefs, _ fromIn: String, _ toIn: String, http: Transport = URLSessionTransport.shared) async throws -> FxRate {
        let from = fromIn.uppercased(), to = toIn.uppercased()
        guard valid(from) && valid(to) else { throw KLError("Use 3-letter currency codes like USD or PHP.") }
        if from == to { return FxRate(from: from, to: to, rate: 1, date: "", fetchedAt: now()) }
        if let c = cached(prefs, from, to), now() - c.fetchedAt < FRESH_MS { return c }
        var fetched: FxRate? = nil
        do { fetched = try await frankfurter(http, from, to) } catch { fetched = try? await erApi(http, from, to) }
        if let f = fetched { save(prefs, f); return f }
        if var c = cached(prefs, from, to) ?? reverse(prefs, from, to) { c.stale = true; return c }
        throw KLError("Can't reach the rate service and nothing is saved for \(from) to \(to) yet.")
    }

    public static func rateOn(_ prefs: Prefs, _ fromIn: String, _ toIn: String, _ date: String, http: Transport = URLSessionTransport.shared) async throws -> FxRate {
        let from = fromIn.uppercased(), to = toIn.uppercased()
        guard valid(from) && valid(to) else { throw KLError("Use 3-letter currency codes like USD or PHP.") }
        if from == to { return FxRate(from: from, to: to, rate: 1, date: date, fetchedAt: now()) }
        guard let day = LocalDate.parse(date), day < .now() else { return try await rate(prefs, from, to, http: http) }
        let key = "fxOn_\(from)_\(to)_\(date)"
        if let r = prefs.getStr(key)?.toDoubleOrNull { return FxRate(from: from, to: to, rate: r, date: date, fetchedAt: 0) }
        if var got = try? await frankfurter(http, from, to, date) { prefs.putStr(key, "\(got.rate)"); got.date = date; return got }
        var r = try await rate(prefs, from, to, http: http); r.stale = true; return r
    }

    static func frankfurter(_ http: Transport, _ from: String, _ to: String, _ date: String? = nil) async throws -> FxRate {
        let text = try await http.text("https://api.frankfurter.dev/v2/rates?base=\(from)&quotes=\(to)" + (date.map { "&date=\($0)" } ?? ""))
        let j = J.parse(text)
        if text.trimmed.hasPrefix("[") {
            if let o = j.array.first(where: { $0["quote"].string.equalsIgnoreCase(to) }), let r = o["rate"].double {
                return FxRate(from: from, to: to, rate: r, date: o["date"].string, fetchedAt: now())
            }
        } else if let r = j["rates"][to].double { return FxRate(from: from, to: to, rate: r, date: j["date"].string, fetchedAt: now()) }
        throw KLError("Rate for \(to) not found")
    }

    static func erApi(_ http: Transport, _ from: String, _ to: String) async throws -> FxRate {
        let o = J.parse(try await http.text("https://open.er-api.com/v6/latest/\(from)"))
        guard let r = o["rates"][to].double else { throw KLError("Rate for \(to) not found") }
        let secs = Int(o["time_last_update_unix"].double ?? 0)
        let date = LocalDate(ofEpochDay: secs / 86400).description
        return FxRate(from: from, to: to, rate: r, date: date, fetchedAt: now())
    }

    static func save(_ p: Prefs, _ r: FxRate) { p.putStr("fx_\(r.from)_\(r.to)", "\(r.rate)|\(r.date)|\(r.fetchedAt)") }
    static func cached(_ p: Prefs, _ from: String, _ to: String) -> FxRate? {
        guard let parts = p.getStr("fx_\(from)_\(to)")?.components(separatedBy: "|"), parts.count == 3, let r = Double(parts[0]) else { return nil }
        return FxRate(from: from, to: to, rate: r, date: parts[1], fetchedAt: Int64(parts[2]) ?? 0)
    }
    static func reverse(_ p: Prefs, _ from: String, _ to: String) -> FxRate? {
        cached(p, to, from).map { FxRate(from: from, to: to, rate: 1 / $0.rate, date: $0.date, fetchedAt: $0.fetchedAt) }
    }
}
