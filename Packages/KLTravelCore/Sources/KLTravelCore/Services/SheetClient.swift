import Foundation

// Port of planner/net/SheetClient.kt: the Sheets and Drive REST APIs with the signed-in Google account's token.

public struct SheetException: Error, LocalizedError, Equatable { public let message: String; public var errorDescription: String? { message }; public init(_ m: String) { message = m } }
public struct PingResult: Sendable { public let user: String }
public struct SheetInfo: Sendable, Equatable { public let title: String, eventsTab: String, lodgingTab: String }
public struct AppendResult: Sendable, Equatable { public let appended: Int, skippedDuplicates: Int, firstRow: Int }
public struct CreatedTrip: Sendable, Equatable { public let id: String, url: String, name: String }
public struct StructureFix: Sendable, Equatable { public let tab: String, movedColumns: [String], addedColumns: [String], blockedByColumns: [String] }

public final class SheetClient: @unchecked Sendable {
    public static let EVENT_HEADERS = ["Date", "Start Time", "End Time", "Type", "Title", "Location", "Address", "Flight #",
                                       "Confirmation #", "Cost", "Transport", "Notes", "Seat", "Aircraft", "Cabin", "Currency", "Paid", "Status"]
    public static let EVENT_HEADERS_V1 = Array(EVENT_HEADERS.prefix(15))
    public static let LODGING_HEADERS_V1 = ["Lodging Name", "Address", "Check-In Date", "Check-In Time", "Check-Out Date",
                                            "Check-Out Time", "Confirmation #", "Phone", "Cost", "Notes"]
    public static let LODGING_HEADERS_V2 = LODGING_HEADERS_V1 + ["Website"]
    public static let LODGING_HEADERS_V3 = LODGING_HEADERS_V2 + ["Type"]
    public static let LODGING_HEADERS = LODGING_HEADERS_V3 + ["Currency", "Paid"]
    public static let TEMPLATE_ID = "1MJ4WKVJwA5wH8YEtU49SzjKEl8cdId8kQz94jEKgKLo"

    let transport: Transport
    let accessToken: () async throws -> String
    var tabGids: [String: Int] = [:]
    public var log: (String) -> Void = { _ in }

    public init(_ transport: Transport, accessToken: @escaping () async throws -> String) { self.transport = transport; self.accessToken = accessToken }

    static func headersFor(_ tab: String) -> [String] { tab == "Events" ? EVENT_HEADERS : LODGING_HEADERS }

    static let SHEETS_EPOCH = LocalDate(1899, 12, 30)
    static let BARE_SERIAL = Rx("^\\d{5}(\\.0+)?$")
    static func dateSerial(_ v: String) -> Double? {
        if v.isBlank { return nil }
        if BARE_SERIAL.matches(v.trimmed) { return Double(v.trimmed) }
        guard let d = LocalDate.parse(v) else { return nil }
        return Double(LocalDate.daysBetween(SHEETS_EPOCH, d))
    }
    static func dateColsFor(_ tab: String) -> Set<Int> {
        tab == "Events" ? [EVENT_HEADERS.firstIndex(of: "Date")!, EVENT_HEADERS.firstIndex(of: "Paid")!]
            : [LODGING_HEADERS.firstIndex(of: "Check-In Date")!, LODGING_HEADERS.firstIndex(of: "Check-Out Date")!, LODGING_HEADERS.firstIndex(of: "Paid")!]
    }
    static func enc(_ s: String) -> String { WebLink.enc(s) }
    static func colLetter(_ n: Int) -> String {
        var x = n, s = ""
        while x > 0 { let r = (x - 1) % 26; s = String(UnicodeScalar(UInt8(65 + r))) + s; x = (x - r - 1) / 26 }
        return s
    }

    @discardableResult
    func call(_ method: String, _ url: String, _ body: Any? = nil) async throws -> J {
        let headers = ["Authorization": "Bearer \(try await accessToken())", "Content-Type": "application/json; charset=utf-8"]
        let bodyText = body.map { String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }
        let res = try await transport.send(method, url, headers: headers, body: bodyText)
        let text = res.body.trimmed
        let tail = url.substringAfter("googleapis.com/").substringBefore("?")
        if !text.isEmpty && !text.hasPrefix("{") {
            log("google \(method) \(tail) -> HTTP \(res.code), non-JSON body: \(Rx("\\s+").replace(text.take(200), " "))")
            throw SheetException("Google returned something unreadable (HTTP \(res.code)), not the API response expected.")
        }
        let j = text.isEmpty ? J([String: Any]()) : J.parse(text)
        if !(200...299).contains(res.code) {
            let msg = j["error"]["message"].string.ifBlank("Google API error (HTTP \(res.code))")
            log("google \(method) \(tail) -> HTTP \(res.code), error: \(msg)")
            throw SheetException(Self.friendlyError(res.code, msg))
        }
        log("google \(method) \(tail) -> HTTP \(res.code) ok")
        return j
    }
    static func friendlyError(_ code: Int, _ msg: String) -> String {
        switch code {
        case 404: "Can't find that sheet with this Google account. Open it while signed in as this account, or share it with this account."
        case 403: "This Google account doesn't have access to that sheet. Share it with this account (or open it while signed in as this account)."
        default: msg
        }
    }

    public func ping() async throws -> PingResult {
        PingResult(user: try await call("GET", "https://www.googleapis.com/drive/v3/about?fields=\(Self.enc("user(emailAddress)"))")["user"]["emailAddress"].string)
    }
    public func pingWithRetry(attempts: Int = 4, initialDelayMs: UInt64 = 800) async throws -> PingResult {
        var wait = initialDelayMs; var last: Error? = nil
        for i in 0..<attempts {
            if i > 0 { try? await Task.sleep(nanoseconds: wait * 1_000_000); wait = min(wait * 2, 4000) }
            do { return try await ping() } catch { last = error }
        }
        throw last ?? SheetException("ping failed")
    }

    func tabTitles(_ sheetId: String) async throws -> (String, [String]) {
        let j = try await call("GET", "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId)?fields=\(Self.enc("properties.title,sheets.properties(title,sheetId)"))")
        let props = j["sheets"].array.map { $0["properties"] }
        for p in props { if let g = p["sheetId"].int { tabGids[p["title"].string] = g } }
        return (j["properties"]["title"].string, props.map { $0["title"].string })
    }

    func formatAsDates(_ sheetId: String, _ tabTitle: String, _ cells: [(Int, Int)], values: [Double]? = nil) async throws -> Int {
        guard let gid = tabGids[tabTitle], !cells.isEmpty else { return 0 }
        let requests: [[String: Any]] = cells.enumerated().map { (i, rc) in
            var cell: [String: Any] = ["userEnteredFormat": ["numberFormat": ["type": "DATE", "pattern": "yyyy-mm-dd"]]]
            if let values { cell["userEnteredValue"] = ["numberValue": values[i]] }
            return ["repeatCell": ["range": ["sheetId": gid, "startRowIndex": rc.0 - 1, "endRowIndex": rc.0, "startColumnIndex": rc.1, "endColumnIndex": rc.1 + 1],
                                   "cell": cell,
                                   "fields": values != nil ? "userEnteredValue,userEnteredFormat.numberFormat" : "userEnteredFormat.numberFormat"]]
        }
        try await call("POST", "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId):batchUpdate", ["requests": requests])
        return cells.count
    }

    public func fixDateCells(_ sheetId: String, _ tabTitle: String, _ tab: String, _ rows: [[String]]) async throws -> Int {
        let cols = Self.dateColsFor(tab).sorted()
        var cells: [(Int, Int)] = [], values: [Double] = []
        for (i, r) in rows.dropFirst().enumerated() { for c in cols {
            let v = (r.getOrNil(c) ?? "").trimmed
            if Self.BARE_SERIAL.matches(v) { cells.append((i + 2, c)); values.append(Double(v)!) }
        } }
        return try await formatAsDates(sheetId, tabTitle, cells, values: values)
    }

    static func resolveTab(_ titles: [String], _ name: String) throws -> String {
        if titles.contains(name) { return name }
        if name == "Lodging" && titles.contains("Hotels") { return "Hotels" }
        throw SheetException("Tab \"\(name)\" not found. Keep the template tab names.")
    }

    func readTabRows(_ sheetId: String, _ tabTitle: String, _ width: Int) async throws -> [[String]] {
        let range = "\(tabTitle)!A1:\(Self.colLetter(width))"
        let j = try await call("GET", "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId)?ranges=\(Self.enc(range))&fields=\(Self.enc("sheets.data.rowData.values.formattedValue"))")
        return j["sheets"][0]["data"][0]["rowData"].array.map { r in
            let vals = r["values"].array
            return (0..<width).map { c in c < vals.count ? vals[c]["formattedValue"].string : "" }
        }
    }

    func writeRange(_ sheetId: String, _ range: String, _ values: [[Any]]) async throws {
        try await call("PUT", "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId)/values/\(Self.enc(range))?valueInputOption=RAW",
                       ["range": range, "majorDimension": "ROWS", "values": values])
    }
    func writeCell(_ sheetId: String, _ range: String, _ value: String) async throws { try await writeRange(sheetId, range, [[value]]) }

    func checkHeaders(_ sheetId: String, _ tabTitle: String, _ tab: String, _ rows: [[String]]) async throws -> [[String]] {
        var effective = rows
        func pad(_ a: [String], _ n: Int) -> [String] { a + Array(repeating: "", count: max(0, n - a.count)) }
        if tab == "Lodging" {
            var header = rows.first ?? []
            var dataRows = Array(rows.dropFirst())
            if Array(header.prefix(10)) == Self.LODGING_HEADERS_V1 && (header.getOrNil(10) ?? "") == "Type" {
                var values: [[Any]] = [["Website", "Type"]]
                for r in dataRows { values.append(["", r.getOrNil(10) ?? ""]) }
                try await writeRange(sheetId, "\(tabTitle)!K1:L\(1 + dataRows.count)", values)
                header = pad(header, 12); header[10] = "Website"; header[11] = "Type"
                dataRows = dataRows.map { r in var p = pad(r, 12); let old = p[10]; p[10] = ""; p[11] = old; return p }
            }
            if (header.getOrNil(10) ?? "").isBlank && Array(header.prefix(10)) == Self.LODGING_HEADERS_V1 {
                try await writeCell(sheetId, "\(tabTitle)!K1", "Website")
                header = pad(header, 11); header[10] = "Website"
            }
            if (header.getOrNil(11) ?? "").isBlank && (header.getOrNil(10) ?? "") == "Website" {
                try await writeCell(sheetId, "\(tabTitle)!L1", "Type")
                header = pad(header, 12); header[11] = "Type"
            }
            effective = [header] + dataRows
        }
        do {
            let old = tab == "Events" ? Self.EVENT_HEADERS_V1 : Self.LODGING_HEADERS_V3
            let want = Self.headersFor(tab)
            let header = effective.first ?? []
            var n = old.count
            if Array(header.prefix(n)) == old {
                while n < want.count && (header.getOrNil(n) ?? "") == want[n] { n += 1 }
                if n < want.count && !(n..<want.count).contains(where: { (header.getOrNil($0) ?? "").isNotBlank }) {
                    let add = Array(want[n...])
                    try await writeRange(sheetId, "\(tabTitle)!\(Self.colLetter(n + 1))1:\(Self.colLetter(want.count))1", [add])
                    effective = [Array(header.prefix(n)) + add] + Array(effective.dropFirst())
                }
            }
        }
        let want = Self.headersFor(tab), have = effective.first ?? []
        for i in want.indices {
            let got = have.getOrNil(i) ?? ""
            if got != want[i] {
                throw SheetException("Header row of \"\(tabTitle)\" does not match the template (column \(i + 1) should be \"\(want[i])\" but is \"\(got)\").")
            }
        }
        return effective
    }

    static func dupKey(_ tab: String, _ row: [String]) -> String? {
        let conf = (tab == "Events" ? row.getOrNil(8) ?? "" : row.getOrNil(6) ?? "").trimmed.lowercased()
        if conf.isBlank { return nil }
        let ident = tab == "Events" ? "\((row.getOrNil(0) ?? "").trimmed)|\((row.getOrNil(4) ?? "").trimmed)"
            : "\((row.getOrNil(2) ?? "").trimmed)|\((row.getOrNil(0) ?? "").trimmed)"
        return "\(conf)|\(ident.lowercased())"
    }
    static func parseFirstRow(_ updatedRange: String) -> Int {
        let after = updatedRange.substringAfter("!", missing: "")
        return Int(String(after.drop { !$0.isNumber }.prefix { $0.isNumber })) ?? 0
    }

    static func cellValue(_ v: String, _ c: Int, dateCols: Set<Int>, costCol: Int) -> Any {
        if dateCols.contains(c), let s = dateSerial(v) { return s }
        if c == costCol && v.isNotBlank, let d = Double(v) { return d }
        return v
    }

    public func validate(_ sheetId: String) async throws -> SheetInfo {
        let (title, titles) = try await tabTitles(sheetId)
        let ev = try Self.resolveTab(titles, "Events"), lo = try Self.resolveTab(titles, "Lodging")
        _ = try await checkHeaders(sheetId, ev, "Events", try await readTabRows(sheetId, ev, Self.EVENT_HEADERS.count))
        _ = try await checkHeaders(sheetId, lo, "Lodging", try await readTabRows(sheetId, lo, Self.LODGING_HEADERS.count))
        return SheetInfo(title: title, eventsTab: ev, lodgingTab: lo)
    }

    public func append(_ sheetId: String, _ tab: String, _ rows: [[String]]) async throws -> AppendResult {
        let (_, titles) = try await tabTitles(sheetId)
        let tabTitle = try Self.resolveTab(titles, tab)
        let headers = Self.headersFor(tab), width = headers.count
        let costCol = headers.firstIndex(of: "Cost")!, dateCols = Self.dateColsFor(tab)
        let existingRows = try await checkHeaders(sheetId, tabTitle, tab, try await readTabRows(sheetId, tabTitle, width))
        var existing = Set(existingRows.dropFirst().compactMap { Self.dupKey(tab, $0) })
        var toWrite: [[String]] = [], skipped = 0
        for raw in rows {
            let row = (0..<width).map { raw.getOrNil($0) ?? "" }
            if row.allSatisfy({ $0.isBlank }) { continue }
            let key = Self.dupKey(tab, row)
            if let key, existing.contains(key) { skipped += 1; continue }
            if let key { existing.insert(key) }
            toWrite.append(row)
        }
        if toWrite.isEmpty { return AppendResult(appended: 0, skippedDuplicates: skipped, firstRow: 0) }
        let values: [[Any]] = toWrite.map { row in row.enumerated().map { Self.cellValue($0.element, $0.offset, dateCols: dateCols, costCol: costCol) } }
        let url = "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId)/values/\(Self.enc("\(tabTitle)!A1")):append?valueInputOption=RAW&insertDataOption=INSERT_ROWS"
        let j = try await call("POST", url, ["range": "\(tabTitle)!A1", "majorDimension": "ROWS", "values": values])
        let firstRow = Self.parseFirstRow(j["updates"]["updatedRange"].string)
        if firstRow > 0 {
            let cells = toWrite.indices.flatMap { i in dateCols.sorted().filter { Self.dateSerial(toWrite[i].getOrNil($0) ?? "") != nil }.map { (firstRow + i, $0) } }
            do { _ = try await formatAsDates(sheetId, tabTitle, cells) } catch { log("sheet: couldn't format the new rows' dates: \(error)") }
            try? await formatCosts(sheetId, tabTitle, tab, toWrite.enumerated().map { (firstRow + $0.offset, $0.element) })
        }
        return AppendResult(appended: toWrite.count, skippedDuplicates: skipped, firstRow: firstRow)
    }

    public func rawRows(_ sheetId: String, _ tab: String, width: Int? = nil) async throws -> (String, [[String]]) {
        let (_, titles) = try await tabTitles(sheetId)
        let tabTitle = try Self.resolveTab(titles, tab)
        return (tabTitle, try await readTabRows(sheetId, tabTitle, width ?? Self.headersFor(tab).count + 10))
    }

    public func fixStructure(_ sheetId: String, _ tab: String) async throws -> StructureFix {
        let canonical = Self.headersFor(tab)
        let (tabTitle, rows) = try await rawRows(sheetId, tab)
        let header = rows.first ?? []
        func norm(_ s: String) -> String { s.trimmed.lowercased() }
        let canonicalNorm = Set(canonical.map(norm))
        var byLabel: [String: Int] = [:]; for (i, h) in header.enumerated() { byLabel[norm(h)] = i }
        let source = canonical.map { byLabel[norm($0)] }
        let data = Array(rows.dropFirst())
        let blocked = header.enumerated().filter { (i, h) in
            i < canonical.count && h.isNotBlank && !canonicalNorm.contains(norm(h)) && data.contains { ($0.getOrNil(i) ?? "").isNotBlank }
        }.map { $0.element }
        if !blocked.isEmpty { return StructureFix(tab: tab, movedColumns: [], addedColumns: [], blockedByColumns: blocked) }
        var moved: [String] = [], added: [String] = []
        for (n, name) in canonical.enumerated() { if source[n] == nil { added.append(name) } else if source[n] != n { moved.append(name) } }
        if moved.isEmpty && added.isEmpty { return StructureFix(tab: tab, movedColumns: [], addedColumns: [], blockedByColumns: []) }
        let costCol = canonical.firstIndex(of: "Cost")!, dateCols = Self.dateColsFor(tab)
        var values: [[Any]] = [canonical]
        for r in data { values.append(canonical.indices.map { n in Self.cellValue(source[n].flatMap { r.getOrNil($0) } ?? "", n, dateCols: dateCols, costCol: costCol) }) }
        try await writeRange(sheetId, "\(tabTitle)!A1:\(Self.colLetter(canonical.count))\(1 + data.count)", values)
        return StructureFix(tab: tab, movedColumns: moved, addedColumns: added, blockedByColumns: [])
    }

    public func writeRow(_ sheetId: String, _ tabTitle: String, _ tab: String, _ rowNum: Int, _ cells: [String]) async throws {
        if cells.count > min(Self.EVENT_HEADERS_V1.count, Self.LODGING_HEADERS_V3.count) {
            _ = try? await checkHeaders(sheetId, tabTitle, tab, try await readTabRows(sheetId, tabTitle, Self.headersFor(tab).count))
        }
        let costCol = Self.headersFor(tab).firstIndex(of: "Cost")!, dateCols = Self.dateColsFor(tab)
        let row = cells.enumerated().map { Self.cellValue($0.element, $0.offset, dateCols: dateCols, costCol: costCol) }
        try await writeRange(sheetId, "\(tabTitle)!A\(rowNum):\(Self.colLetter(cells.count))\(rowNum)", [row])
        _ = try? await formatAsDates(sheetId, tabTitle, dateCols.sorted().filter { Self.dateSerial(cells.getOrNil($0) ?? "") != nil }.map { (rowNum, $0) })
        try? await formatCosts(sheetId, tabTitle, tab, [(rowNum, cells)])
    }

    /// 5.12.0: writes just an event's Status cell ("Skipped", or "" to undo). False when the row isn't in the sheet any more.
    public func setEventStatus(_ sheetId: String, _ key: EditMatch.Key, _ status: String) async throws -> Bool {
        let (tabTitle, rows) = try await rawRows(sheetId, "Events", width: Self.EVENT_HEADERS.count)
        _ = try? await checkHeaders(sheetId, tabTitle, "Events", rows)
        guard let rowNum = EditMatch.find(rows, key) else { return false }
        try await writeRange(sheetId, "\(tabTitle)!\(Self.colLetter(Self.EVENT_HEADERS.firstIndex(of: "Status")! + 1))\(rowNum)", [[status]])
        return true
    }

    func formatCosts(_ sheetId: String, _ tabTitle: String, _ tab: String, _ rows: [(Int, [String])]) async throws {
        guard let gid = tabGids[tabTitle] else { return }
        let h = Self.headersFor(tab), costCol = h.firstIndex(of: "Cost")!, curCol = h.firstIndex(of: "Currency")!
        var requests: [[String: Any]] = []
        for (rowNum, r) in rows {
            let cur = (r.getOrNil(curCol) ?? "").trimmed
            if cur.isEmpty || cur == "USD" || (r.getOrNil(costCol) ?? "").isBlank { continue }
            requests.append(["repeatCell": ["range": ["sheetId": gid, "startRowIndex": rowNum - 1, "endRowIndex": rowNum, "startColumnIndex": costCol, "endColumnIndex": costCol + 1],
                                            "cell": ["userEnteredFormat": ["numberFormat": ["type": "CURRENCY", "pattern": Money.sheetPattern(cur)]]],
                                            "fields": "userEnteredFormat.numberFormat"]])
        }
        if !requests.isEmpty { try await call("POST", "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId):batchUpdate", ["requests": requests]) }
    }

    public func recent(_ sheetId: String, _ tab: String, n: Int = 15) async throws -> [[String]] {
        let (_, titles) = try await tabTitles(sheetId)
        let t = try Self.resolveTab(titles, tab)
        return Array(try await readTabRows(sheetId, t, Self.headersFor(tab).count).dropFirst().suffix(min(max(n, 1), 50)))
    }

    // ---- the trip sheet's "Group" tab ----
    public func groupRows(_ sheetId: String) async throws -> [[String]]? {
        let (_, titles) = try await tabTitles(sheetId)
        guard titles.contains(TripGroup.TAB) else { return nil }
        return try await readTabRows(sheetId, TripGroup.TAB, TripGroup.HEADER.count)
    }
    public func ensureGroupTab(_ sheetId: String) async throws {
        let (_, titles) = try await tabTitles(sheetId)
        if titles.contains(TripGroup.TAB) { return }
        try await call("POST", "https://sheets.googleapis.com/v4/spreadsheets/\(sheetId):batchUpdate", ["requests": [["addSheet": ["properties": ["title": TripGroup.TAB]]]]])
        try await writeGroupRow(sheetId, 1, TripGroup.HEADER)
    }
    public func writeGroupRow(_ sheetId: String, _ rowNum: Int, _ cells: [String]) async throws { try await writeGroupCells(sheetId, rowNum, 1, cells) }
    public func writeGroupCells(_ sheetId: String, _ rowNum: Int, _ firstCol: Int, _ cells: [String]) async throws {
        try await writeRange(sheetId, "\(TripGroup.TAB)!\(Self.colLetter(firstCol))\(rowNum):\(Self.colLetter(firstCol + cells.count - 1))\(rowNum)", [cells])
    }
    public func addEditor(_ sheetId: String, _ email: String) async throws {
        try await call("POST", "https://www.googleapis.com/drive/v3/files/\(sheetId)/permissions?sendNotificationEmail=true", ["role": "writer", "type": "user", "emailAddress": email.trimmed])
    }
    public func isSharedByLink(_ sheetId: String) async throws -> Bool {
        try await call("GET", "https://www.googleapis.com/drive/v3/files/\(sheetId)/permissions?fields=\(Self.enc("permissions(type,role)"))")["permissions"].array.contains { $0["type"].string == "anyone" }
    }
    public func sharedWithEmails(_ sheetId: String) async throws -> [String] {
        try await call("GET", "https://www.googleapis.com/drive/v3/files/\(sheetId)/permissions?fields=\(Self.enc("permissions(type,emailAddress)"))")["permissions"].array
            .filter { $0["type"].string == "user" }.compactMap { let e = $0["emailAddress"].string.trimmed.lowercased(); return e.isEmpty ? nil : e }
    }
    public func shareByLink(_ sheetId: String) async throws {
        try await call("POST", "https://www.googleapis.com/drive/v3/files/\(sheetId)/permissions", ["role": "reader", "type": "anyone"])
    }
    public func createTrip(_ name: String) async throws -> CreatedTrip {
        let j = try await call("POST", "https://www.googleapis.com/drive/v3/files/\(Self.TEMPLATE_ID)/copy?fields=\(Self.enc("id,name"))", ["name": name])
        let id = j["id"].string
        try await call("POST", "https://www.googleapis.com/drive/v3/files/\(id)/permissions", ["role": "reader", "type": "anyone"])
        return CreatedTrip(id: id, url: "https://docs.google.com/spreadsheets/d/\(id)/edit", name: j["name"].str ?? name)
    }
}
