import Foundation

// Ports of planner/net/MasterConfigClient.kt, net/GroupStore.kt and net/LinkAccess.kt.

public struct MasterConfigException: Error, LocalizedError { public let message: String, code: Int; public var errorDescription: String? { message } }
public struct MasterConfigRead: Sendable, Equatable { public let sheetId: String, created: Bool, values: [String: String], tab: String }

public final class MasterConfigClient: @unchecked Sendable {
    let transport: Transport, accessToken: () async throws -> String, email: String
    let sheets = "https://sheets.googleapis.com/v4/spreadsheets"
    public init(_ transport: Transport, accessToken: @escaping () async throws -> String, email: String = "") { self.transport = transport; self.accessToken = accessToken; self.email = email }
    static func enc(_ s: String) -> String { WebLink.enc(s) }

    @discardableResult
    func call(_ method: String, _ url: String, _ body: Any? = nil, api: String = "Sheets") async throws -> J {
        var h = ["Authorization": "Bearer \(try await accessToken())"]
        if body != nil { h["Content-Type"] = "application/json; charset=utf-8" }
        let r: HttpResult
        do { r = try await transport.send(method, url, headers: h, body: body.map { String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }) }
        catch is NetworkException { throw MasterConfigException(message: MasterConfig.explain(0, "", api: api, email: email), code: 0) }
        catch let e as URLError where NetRetry.isBlip(e) { throw MasterConfigException(message: MasterConfig.explain(0, "", api: api, email: email), code: 0) }
        if !(200...299).contains(r.code) { throw MasterConfigException(message: MasterConfig.explain(r.code, r.body, api: api, email: email), code: r.code) }
        return r.body.isBlank ? J([String: Any]()) : J.parse(r.body)
    }

    public func find() async throws -> String? {
        let q = "name = '\(MasterConfig.SHEET_NAME)' and mimeType = 'application/vnd.google-apps.spreadsheet' and trashed = false and 'me' in owners"
        let j = try await call("GET", "https://www.googleapis.com/drive/v3/files?q=\(Self.enc(q))&orderBy=modifiedTime%20desc&pageSize=5&spaces=drive&fields=files(id%2Cname)", api: "Drive")
        let id = j["files"].array.first { $0["name"].string == MasterConfig.SHEET_NAME }?["id"].string
        return id?.isBlank == false ? id : nil
    }

    public func create() async throws -> String {
        let tabs = ["Projects", "Keys", "Accounts", MasterConfig.APP_TAB]
        let id = try await call("POST", sheets, ["properties": ["title": MasterConfig.SHEET_NAME], "sheets": tabs.map { ["properties": ["title": $0]] }])["spreadsheetId"].string
        if id.isBlank { throw MasterConfigException(message: "Google didn't make the KL Master Config sheet. Try \"Check my setup sheet\" again.", code: 500) }
        try await write(id, [("Projects!A1:H1", MasterConfig.PROJECTS_HEADERS), ("Keys!A1:D1", MasterConfig.KEYS_HEADERS), ("Keys!A2:D2", MasterConfig.KEYS_ROWS[0]),
                             ("Keys!A3:D3", MasterConfig.KEYS_ROWS[1]), ("Accounts!A1:D1", MasterConfig.ACCOUNTS_HEADERS),
                             ("\(MasterConfig.quote(MasterConfig.APP_TAB))!A1:B1", ["Setting", "Value"])])
        return id
    }
    public func tabTitles(_ id: String) async throws -> [String] { try await call("GET", "\(sheets)/\(id)?fields=sheets.properties.title")["sheets"].array.map { $0["properties"]["title"].string } }
    public func rows(_ id: String, _ range: String) async throws -> [[String]] { try await call("GET", "\(sheets)/\(id)/values/\(Self.enc(range))")["values"].array.map { $0.array.map { $0.string } } }
    public func addTab(_ id: String, _ title: String) async throws { try await call("POST", "\(sheets)/\(id):batchUpdate", ["requests": [["addSheet": ["properties": ["title": title]]]]]) }
    public func write(_ id: String, _ cells: [(String, [String])]) async throws {
        if cells.isEmpty { return }
        try await call("POST", "\(sheets)/\(id)/values:batchUpdate", ["valueInputOption": "RAW", "data": cells.map { ["range": $0.0, "values": [$0.1]] }])
    }

    public func sync(savedId: String, known: [(String, String)], packageName: String, version: String, sha1: String, projectId: String) async throws -> MasterConfigRead {
        var created = false, id = savedId
        var titles: [String]? = nil
        if id.isNotBlank {
            do { titles = try await tabTitles(id) } catch let e as MasterConfigException {
                if !(e.code == 404 || (e.code == 403 && !e.message.contains("turned on"))) { throw e }
            }
        }
        if titles == nil {
            if let f = try await find() { id = f } else { id = try await create(); created = true }
            titles = try await tabTitles(id)
        }
        let t = titles!
        var tab = MasterConfig.APP_TAB
        var appRows = t.contains(tab) ? try await rows(id, "\(MasterConfig.quote(tab))!A:B") : []
        var values = MasterConfig.parse(appRows)
        if !t.contains(tab) {
            if let first = t.first(where: { !["Projects", "Keys", "Accounts"].contains($0) }), first == t.first {
                let fv = MasterConfig.parse(try await rows(id, "\(MasterConfig.quote(first))!A:B"))
                let pkg = fv[MasterConfig.PACKAGE_NAME] ?? ""
                if pkg.isEmpty || pkg == packageName { values = fv; tab = first }
            }
            if tab == MasterConfig.APP_TAB { try await addTab(id, tab) }
            appRows = tab == MasterConfig.APP_TAB ? [] : try await rows(id, "\(MasterConfig.quote(tab))!A:B")
        }
        var writes = MasterConfig.tabWrites(tab, appRows, known)
        if t.contains("Projects") { writes += MasterConfig.projectsWrites(try await rows(id, "Projects!A:H"), packageName: packageName, version: version, sha1: sha1, projectId: projectId) }
        try await write(id, writes)
        return MasterConfigRead(sheetId: id, created: created, values: values, tab: tab)
    }
}

// MARK: Group store

public struct GroupException: Error, LocalizedError, Equatable {
    public static let NO_EDIT = "NO_EDIT"
    public let message: String
    public init(_ m: String) { message = m }
    public var errorDescription: String? { message }
}

public protocol GroupStore: AnyObject, Sendable {
    func read(_ sheetId: String) async throws -> [GroupMember]
    func save(_ sheetId: String, _ m: GroupMember) async throws
    func ping(_ sheetId: String, _ target: GroupMember, from: String, at: Date) async throws
    func addPerson(_ sheetId: String, _ email: String) async throws
    func saveBattery(_ sheetId: String, _ email: String, level: Int, at: Date) async throws -> Bool
}

public final class SheetsGroupStore: GroupStore, @unchecked Sendable {
    let client: () -> SheetClient?, publicTab: (String, String) async -> [[String]]?
    public init(client: @escaping () -> SheetClient?, publicTab: @escaping (String, String) async -> [[String]]?) { self.client = client; self.publicTab = publicTab }
    func need() throws -> SheetClient { guard let c = client() else { throw GroupException("Connect your Google account first (More > Planner settings).") }; return c }

    public func read(_ sheetId: String) async throws -> [GroupMember] {
        var rows: [[String]]? = nil
        if let c = client() { rows = (try? await c.groupRows(sheetId)) ?? nil; if rows == nil { rows = await publicTab(sheetId, TripGroup.TAB) } }
        else { rows = await publicTab(sheetId, TripGroup.TAB) }
        return TripGroup.parse(rows ?? [])
    }
    public func save(_ sheetId: String, _ m: GroupMember) async throws {
        let c = try need()
        try await wrap {
            try await c.ensureGroupTab(sheetId)
            let rows = try await c.groupRows(sheetId) ?? []
            let members = TripGroup.parse(rows)
            let rowNum = members.first { $0.key == m.key }?.row ?? (max(1, members.map { $0.row }.max() ?? 1) + 1)
            let cells = TripGroup.row(m)
            try await c.writeGroupCells(sheetId, rowNum, 1, Array(cells.prefix(9)))
            if m.lowBatteryAt != nil { try await c.writeGroupCells(sheetId, rowNum, 12, [cells[11]]) }
            if m.batteryAt != nil {
                if (rows.first?.getOrNil(TripGroup.COL_BATTERY_AT - 1) ?? "").trimmed != "Battery at" { try await self.headerBatteryAt(c, sheetId) }
                try await c.writeGroupCells(sheetId, rowNum, TripGroup.COL_BATTERY_AT, [cells[12]])
            }
        }
    }
    public func saveBattery(_ sheetId: String, _ email: String, level: Int, at: Date) async throws -> Bool {
        let c = try need()
        var ok = false
        try await wrap {
            guard let rows = try await c.groupRows(sheetId), let me = TripGroup.parse(rows).first(where: { $0.key == email.trimmed.lowercased() }) else { return }
            try await c.writeGroupCells(sheetId, me.row, TripGroup.COL_BATTERY, [String(level)])
            if (rows.first?.getOrNil(TripGroup.COL_BATTERY_AT - 1) ?? "").trimmed != "Battery at" { try await self.headerBatteryAt(c, sheetId) }
            try await c.writeGroupCells(sheetId, me.row, TripGroup.COL_BATTERY_AT, [TripGroup.str(at)])
            ok = true
        }
        return ok
    }
    func headerBatteryAt(_ c: SheetClient, _ sheetId: String) async throws { try await c.writeGroupCells(sheetId, 1, TripGroup.COL_BATTERY_AT, [TripGroup.HEADER[TripGroup.COL_BATTERY_AT - 1]]) }
    public func ping(_ sheetId: String, _ target: GroupMember, from: String, at: Date) async throws {
        let c = try need()
        try await wrap { if target.row >= 2 { try await c.writeGroupCells(sheetId, target.row, 10, [from, TripGroup.str(at)]) } }
    }
    public func addPerson(_ sheetId: String, _ email: String) async throws { let c = try need(); try await wrap { try await c.addEditor(sheetId, email) } }

    static let NO_EDIT_RE = Rx("\\b(403|401)\\b|PERMISSION|permission|doesn't have access")
    func wrap(_ block: () async throws -> Void) async throws {
        do { try await block() } catch let e as GroupException { throw e } catch {
            let m = error.localizedDescription
            throw Self.NO_EDIT_RE.containsMatch(in: m) ? GroupException(GroupException.NO_EDIT) : GroupException(m.ifBlank("Couldn't reach the trip sheet."))
        }
    }
}

// MARK: Link access

public enum LinkAccess {
    public enum State: Sendable { case PUBLIC, NOT_PUBLIC, UNKNOWN, NO_SHEET }
    public struct Drive: Sendable { public let isShared: @Sendable (String) async throws -> Bool, share: @Sendable (String) async throws -> Void
        public init(isShared: @escaping @Sendable (String) async throws -> Bool, share: @escaping @Sendable (String) async throws -> Void) { self.isShared = isShared; self.share = share } }

    /// Reads the sheet without signing in, like another person's app. True = readable, false = not, nil = offline.
    public static func publicRead(_ http: Transport, _ sheetId: String) async -> Bool? {
        do {
            let r = try await http.get("https://docs.google.com/spreadsheets/d/\(sheetId)/export?format=csv")
            if !(200...299).contains(r.code) { return false }
            return !r.body.prefix(200).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<")
        } catch { return nil }
    }
    public static func check(_ sheetId: String?, drive: Drive?, read: (String) async -> Bool?) async -> State {
        guard let id = sheetId, id.isNotBlank else { return .NO_SHEET }
        if let d = drive, let s = try? await d.isShared(id) { return s ? .PUBLIC : .NOT_PUBLIC }
        switch await read(id) { case true?: return .PUBLIC; case false?: return .NOT_PUBLIC; case nil: return .UNKNOWN }
    }
    public static func count(_ drive: [String]?, _ group: [String], me: String?) -> Int? {
        if drive == nil && group.isEmpty { return nil }
        let mine = me?.trimmed.lowercased()
        return Set(((drive ?? []) + group.map { $0.trimmed.lowercased() }).filter { $0.isNotBlank && $0 != mine }).count
    }
}
