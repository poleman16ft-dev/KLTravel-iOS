import Foundation

// Ports of planner/net/ImapClient.kt (accounts, providers, travel filter), SearchDepth.kt, TripMailSearch.kt,
// OutlookApiClient.kt and DebugLog.kt.

public struct EmailAccount: Codable, Hashable, Sendable, Identifiable {
    public var id: String, label: String, provider: String, host: String, port: Int = 993, user: String
    /// Kept in the Keychain by the app, never in this struct when saved (see PlannerStore).
    public var password: String
    public var ssl: Bool = true, folder: String = "INBOX", oauth: Bool = false
    /// Outlook OAuth accounts only.
    public var refreshToken: String = ""
    public init(id: String, label: String, provider: String, host: String, port: Int = 993, user: String, password: String, ssl: Bool = true,
                folder: String = "INBOX", oauth: Bool = false, refreshToken: String = "") {
        self.id = id; self.label = label; self.provider = provider; self.host = host; self.port = port; self.user = user; self.password = password
        self.ssl = ssl; self.folder = folder; self.oauth = oauth; self.refreshToken = refreshToken
    }
}

public struct ProviderPreset: Hashable, Sendable { public let key: String, label: String, host: String, port: Int, folder: String, help: String }

public enum Providers {
    public static let PRESETS: [ProviderPreset] = [
        .init(key: "gmailapp", label: "Gmail (app password)", host: "imap.gmail.com", port: 993, folder: "INBOX",
              help: "Works for any Gmail account. Tap \"Open Google app passwords\", create one (2-Step Verification must be on), then enter your Gmail address and the 16-character password below. Leave Folder blank for the Inbox, or use [Gmail]/All Mail to search everything."),
        .init(key: "gmail", label: "Gmail (one-tap sign-in, test users only)", host: "imap.gmail.com", port: 993, folder: "INBOX",
              help: "Tap \"Connect Gmail\" below and approve the Google sign-in screen. No app password to create."),
        .init(key: "outlook", label: "Outlook / Hotmail / Live", host: "outlook.office365.com", port: 993, folder: "INBOX",
              help: "Tap \"Connect Outlook\" below and sign in with Microsoft. No app password to create (Microsoft has switched app-password sign-in off for most personal accounts anyway)."),
        .init(key: "yahoo", label: "Yahoo Mail", host: "imap.mail.yahoo.com", port: 993, folder: "INBOX",
              help: "Tap \"Open Yahoo account security\" below, sign in, open External connections, and create an app password there."),
        .init(key: "icloud", label: "iCloud Mail", host: "imap.mail.me.com", port: 993, folder: "INBOX",
              help: "Create an app-specific password at account.apple.com > Sign-In and Security. Use your full iCloud address as the user."),
        .init(key: "aol", label: "AOL Mail", host: "imap.aol.com", port: 993, folder: "INBOX", help: "Create an app password in AOL Account Security."),
        .init(key: "zoho", label: "Zoho Mail", host: "imap.zoho.com", port: 993, folder: "INBOX", help: "Create an application-specific password in Zoho Accounts."),
        .init(key: "gmx", label: "GMX / Mail.com", host: "imap.gmx.com", port: 993, folder: "INBOX", help: "Enable IMAP access in the GMX settings."),
        .init(key: "custom", label: "Other (custom IMAP)", host: "", port: 993, folder: "INBOX", help: "Enter your provider's IMAP server, port 993 with SSL."),
    ]
    public static func byKey(_ key: String) -> ProviderPreset { PRESETS.first { $0.key == key } ?? PRESETS.last! }
    public static let HIDDEN: Set<String> = ["yahoo", "icloud", "aol", "zoho", "gmx", "gmail"]
    public static var VISIBLE: [ProviderPreset] { PRESETS.filter { !HIDDEN.contains($0.key) } }
}

public struct MailException: Error, LocalizedError { public let message: String; public var errorDescription: String? { message }; public init(_ m: String) { message = m } }

public struct SearchDepth: Hashable, Sendable {
    public let sinceDays: Int?, maxMessages: Int, scanLimit: Int, entire: Bool
    public init(_ sinceDays: Int?, _ maxMessages: Int, _ scanLimit: Int, entire: Bool = false) { self.sinceDays = sinceDays; self.maxMessages = maxMessages; self.scanLimit = scanLimit; self.entire = entire }
    public static let DAY_CHOICES = [30, 120, 365, 1095], MAX_CHOICES = [60, 150, 300]
    public static let DEFAULT_DAYS = 120, DEFAULT_MAX = 60, ENTIRE_MAX = 1000
    public static func of(_ days: Int, _ max: Int) -> SearchDepth { SearchDepth(days, max, max * 10) }
    public static let DEFAULT = of(DEFAULT_DAYS, DEFAULT_MAX)
    public static let ENTIRE = SearchDepth(nil, ENTIRE_MAX, Int.max, entire: true)
    public static func daysLabel(_ d: Int) -> String { switch d { case 30: "30 days"; case 120: "4 months"; case 365: "1 year"; case 1095: "3 years"; default: "\(d) days" } }
}

public struct MailFolder: Hashable, Sendable, Identifiable { public let id: String, name: String; public init(_ id: String, _ name: String) { self.id = id; self.name = name } }

public struct TripMailSearch: Hashable, Sendable {
    public var accountId: String, folderId: String, folderName: String, keyword: String = "", everyEmail: Bool = true
    public init(accountId: String, folderId: String, folderName: String, keyword: String = "", everyEmail: Bool = true) {
        self.accountId = accountId; self.folderId = folderId; self.folderName = folderName; self.keyword = keyword; self.everyEmail = everyEmail
    }
    public static let MAX_EMAILS = 300
    public static let DEPTH = SearchDepth(nil, MAX_EMAILS, 5000)
    public func encode() -> String {
        String(data: try! JSONSerialization.data(withJSONObject: ["account": accountId, "folderId": folderId, "folderName": folderName, "keyword": keyword, "everyEmail": everyEmail], options: .sortedKeys), encoding: .utf8)!
    }
    public static func decode(_ s: String?) -> TripMailSearch? {
        guard let s, s.isNotBlank else { return nil }
        let j = J.parse(s)
        guard let a = j["account"].str, let f = j["folderId"].str else { return nil }
        return TripMailSearch(accountId: a, folderId: f, folderName: j["folderName"].str ?? f, keyword: j["keyword"].string, everyEmail: j["everyEmail"].bool ?? true)
    }
    public static func matches(_ keyword: String, from: String, subject: String, body: String) -> Bool {
        let k = keyword.trimmed
        return k.isEmpty || [subject, from, body].contains { $0.containsIgnoreCase(k) }
    }
    public static func keepTripDates(_ drafts: [Draft], start: String, end: String) -> ([Draft], Int) {
        if start.isBlank || end.isBlank { return (drafts, 0) }
        let kept = drafts.filter { (d: Draft) -> Bool in
            switch d {
            case .event(let r, _, _, _): return r.date.isBlank || (r.date >= start && r.date <= end)
            case .lodging(let r, _, _, _): let inn = r.checkInDate, out = r.checkOutDate.ifBlank(inn); return inn.isBlank || (inn <= end && out >= start)
            }
        }
        return (kept, drafts.count - kept.count)
    }
}

public enum MailFilter {
    static let SUBJECT_HINT = Rx("(?i)confirm|itinerary|reservation|booking|e-?ticket|receipt|your trip|flight|check-?in|boarding|your stay|hotel")
    static let PROMO = Rx("(?i)\\b(sale|deal|deals|offer|points|rewards|newsletter|rate your|survey|% off|save up|enjoy your|gift|unsubscribe)\\b")
    static let KEEP = Rx("(?i)confirm|itinerary|receipt")
    static let SENDER_HINT = Rx("(?i)opentable|ihg\\.com|expedia|booking\\.com|airbnb|marriott|hilton|hyatt|southwest|@.*aa\\.com|delta|united\\.com|jetblue|alaskaair|" +
                                "spirit\\.com|flyfrontier|rover\\.com|sevenrooms|stubhub|ticketmaster|chasetravel|cebupacific|kayak|hotels\\.com|vrbo|priceline|orbitz|travelocity|agoda|viator|getyourguide|resy|tock")
    static let DELETED_NAME = Rx("(?i)trash|deleted|deleted (items|messages)|bin|papierkorb|corbeille|papelera")
    public static func looksLikeTravel(_ from: String, _ subject: String) -> Bool {
        if !SUBJECT_HINT.containsMatch(in: subject) && !SENDER_HINT.containsMatch(in: from) { return false }
        if PROMO.containsMatch(in: subject) && !KEEP.containsMatch(in: subject) { return false }
        return true
    }
    /// Kotlin's Regex.matches on the folder's own name (whole string).
    public static func isDeletedName(_ name: String) -> Bool { DELETED_NAME.matches(name) }
}

/// The in-app debug log (Settings > Debug log): newest last, capped.
public final class DebugLog: @unchecked Sendable {
    public static let shared = DebugLog()
    public static let MAX = 300
    private var lines: [String] = []
    private let lock = NSLock()
    public static func log(_ s: String) { shared.add(s) }
    public func add(_ s: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX")
        lock.lock(); lines.append("\(f.string(from: Date())) \(s)"); if lines.count > Self.MAX { lines.removeFirst(lines.count - Self.MAX) }; lock.unlock()
    }
    public var text: String { lock.lock(); defer { lock.unlock() }; return lines.joined(separator: "\n") }
    public func clear() { lock.lock(); lines = []; lock.unlock() }
}

// MARK: Outlook (Microsoft Graph)

public final class OutlookApiClient: @unchecked Sendable {
    let transport: Transport, accessToken: () async throws -> String
    public init(_ transport: Transport, accessToken: @escaping () async throws -> String) { self.transport = transport; self.accessToken = accessToken }
    static func enc(_ s: String) -> String { WebLink.enc(s) }

    func call(_ url: String) async throws -> J {
        let res = try await transport.get(url, headers: ["Authorization": "Bearer \(try await accessToken())"])
        let text = res.body.trimmed
        let j = text.isEmpty ? J([String: Any]()) : J.parse(text)
        if !(200...299).contains(res.code) {
            let msg = j["error"]["message"].string.ifBlank("Microsoft Graph error (HTTP \(res.code))")
            DebugLog.log("outlook GET -> HTTP \(res.code), error: \(msg), body: \(text.take(500))")
            throw MailException(msg)
        }
        return j
    }

    public func testConnection(knownEmail: String = "") async throws -> String {
        _ = try await call("https://graph.microsoft.com/v1.0/me/messages?$top=1&$select=subject")
        return "Connected\(knownEmail.isNotBlank ? " as \(knownEmail)" : "")."
    }

    static func from(_ m: J) -> String { m["from"]["emailAddress"]["address"].string }
    static func day(_ s: String) -> LocalDate? { LocalDate.parse(s.utf16Sub(0, 10)) }

    func body(_ id: String) async throws -> String {
        let b = try await call("https://graph.microsoft.com/v1.0/me/messages/\(Self.enc(id))?$select=body")["body"]
        let content = b["content"].string
        return b["contentType"].string.equalsIgnoreCase("html") ? TextClean.htmlToText(content) : content
    }

    public func fetchCandidates(_ depth: SearchDepth, today: LocalDate = .now()) async throws -> [EmailMessage] {
        let filter = depth.sinceDays.map { "&$filter=" + Self.enc("receivedDateTime ge \(today.minusDays($0))T00:00:00Z") } ?? ""
        var url: String? = "https://graph.microsoft.com/v1.0/me/messages?$top=200&$orderby=\(Self.enc("receivedDateTime desc"))\(filter)&$select=\(Self.enc("subject,from,receivedDateTime,parentFolderId"))"
        var hits: [J] = [], scanned = 0, deleted: Set<String>? = nil
        while let u = url, scanned < depth.scanLimit && hits.count < depth.maxMessages {
            let j = try await call(u)
            for m in j["value"].array {
                scanned += 1
                if !MailFilter.looksLikeTravel(Self.from(m), m["subject"].string) { continue }
                let folder = m["parentFolderId"].string
                if folder.isNotBlank {
                    if deleted == nil { deleted = await deletedFolderIds() }
                    if deleted!.contains(folder) { continue }
                }
                hits.append(m)
                if hits.count >= depth.maxMessages { break }
            }
            url = j["@odata.nextLink"].str.flatMap { $0.isBlank ? nil : $0 }
        }
        var out: [EmailMessage] = []
        for m in hits {
            guard let date = Self.day(m["receivedDateTime"].string) else { continue }
            let id = m["id"].string
            out.append(EmailMessage(id: id, from: Self.from(m), subject: m["subject"].string, date: date, body: try await body(id)))
        }
        DebugLog.log("outlook fetch -> scanned \(scanned), \(out.count) travel-looking, window=\(depth.sinceDays.map { "\($0)d" } ?? "all time")")
        return out
    }

    public func deletedFolderIds() async -> Set<String> {
        do {
            let root = try await call("https://graph.microsoft.com/v1.0/me/mailFolders/deleteditems?$select=id")["id"].string
            var out = Set<String>()
            func walk(_ id: String, _ depth: Int) async throws {
                if id.isBlank || !out.insert(id).inserted || depth > 6 { return }
                var next: String? = "https://graph.microsoft.com/v1.0/me/mailFolders/\(Self.enc(id))/childFolders?includeHiddenFolders=true&$top=250&$select=\(Self.enc("id"))"
                while let n = next {
                    let j = try await call(n)
                    for f in j["value"].array { try await walk(f["id"].string, depth + 1) }
                    next = j["@odata.nextLink"].str.flatMap { $0.isBlank ? nil : $0 }
                }
            }
            try await walk(root, 0)
            return out
        } catch {
            DebugLog.log("outlook: couldn't look up Deleted Items (\(error.localizedDescription.take(80))), not filtering it")
            return []
        }
    }

    public func listFolders() async throws -> [MailFolder] {
        let sel = Self.enc("id,displayName,parentFolderId,childFolderCount")
        struct Raw { let id: String, name: String, parent: String }
        var flat: [String: Raw] = [:], flatOrder: [String] = []
        var deltaOk = true
        do {
            var next: String? = "https://graph.microsoft.com/v1.0/me/mailFolders/delta?$select=\(sel)", pages = 0
            while let n = next, pages < 50 {
                let j = try await call(n); pages += 1
                for f in j["value"].array {
                    let id = f["id"].string; if id.isBlank || !f["@removed"].isNull { continue }
                    if flat[id] == nil { flatOrder.append(id) }
                    flat[id] = Raw(id: id, name: f["displayName"].string.ifBlank("(no name)"), parent: f["parentFolderId"].string)
                }
                next = j["@odata.nextLink"].str.flatMap { $0.isBlank ? nil : $0 }
            }
        } catch {
            DebugLog.log("outlook folders: delta list failed (\(error.localizedDescription.take(80))), using the folder tree only")
            deltaOk = false
        }
        var rootIds = Set<String>()
        func pathOf(_ id: String) -> String {
            var parts: [String] = [], cur = flat[id], guardN = 0
            while let c = cur, !rootIds.contains(c.id), guardN < 12 { parts.append(c.name); cur = flat[c.parent]; guardN += 1 }
            return parts.reversed().joined(separator: "/")
        }
        var byId: [String: String] = [:], order: [String] = []
        var treeCount = 0
        func walk(_ url: String, _ prefix: String, _ depth: Int) async throws {
            var next: String? = url
            while let n = next {
                let j = try await call(n)
                for f in j["value"].array {
                    let id = f["id"].string; if id.isBlank { continue }
                    let name = prefix + f["displayName"].string.ifBlank("(no name)")
                    if depth == 0, f["parentFolderId"].string.isNotBlank { rootIds.insert(f["parentFolderId"].string) }
                    treeCount += 1
                    if byId[id] == nil { order.append(id) }
                    byId[id] = name
                    if (f["childFolderCount"].int ?? 0) > 0 && depth < 8 {
                        try await walk("https://graph.microsoft.com/v1.0/me/mailFolders/\(Self.enc(id))/childFolders?includeHiddenFolders=true&$top=250&$select=\(sel)", "\(name)/", depth + 1)
                    }
                }
                next = j["@odata.nextLink"].str.flatMap { $0.isBlank ? nil : $0 }
            }
        }
        do { try await walk("https://graph.microsoft.com/v1.0/me/mailFolders?includeHiddenFolders=true&$top=250&$select=\(sel)", "", 0) }
        catch {
            if !deltaOk { throw error }
            DebugLog.log("outlook folders: folder tree failed (\(error.localizedDescription.take(80))), using the delta list only")
        }
        if rootIds.isEmpty { for f in flat.values where f.parent.isNotBlank && flat[f.parent] == nil { rootIds.insert(f.parent) } }
        for f in flat.values where f.name.equalsIgnoreCase("Top of Information Store") { rootIds.insert(f.id) }
        for id in flatOrder where byId[id] == nil && !rootIds.contains(id) { order.append(id); byId[id] = pathOf(id) }
        for r in rootIds { byId[r] = nil }
        let deleted = await deletedFolderIds()
        let out = order.compactMap { id in byId[id].flatMap { deleted.contains(id) ? nil : MailFolder(id, $0) } }
        DebugLog.log("outlook folders -> \(out.count) (delta \(flat.count)\(deltaOk ? "" : " failed"), tree \(treeCount))")
        return out.filter { $0.name.equalsIgnoreCase("Inbox") } + out.filter { !$0.name.equalsIgnoreCase("Inbox") }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    public func fetchFolder(_ folderId: String, keyword: String, everyEmail: Bool, depth: SearchDepth = TripMailSearch.DEPTH) async throws -> [EmailMessage] {
        let k = keyword.trimmed.replacingOccurrences(of: "\"", with: "")
        let base = "https://graph.microsoft.com/v1.0/me/mailFolders/\(Self.enc(folderId))/messages?"
        let select = "$select=\(Self.enc("subject,from,receivedDateTime"))"
        var url: String? = k.isEmpty ? "\(base)$top=200&$orderby=\(Self.enc("receivedDateTime desc"))&\(select)" : "\(base)$top=100&$search=\(Self.enc("\"\(k)\""))&\(select)"
        var heads: [J] = [], scanned = 0
        while let u = url, scanned < depth.scanLimit {
            let j = try await call(u)
            for m in j["value"].array {
                scanned += 1
                if !everyEmail && !MailFilter.looksLikeTravel(Self.from(m), m["subject"].string) { continue }
                heads.append(m)
            }
            url = j["@odata.nextLink"].str.flatMap { $0.isBlank ? nil : $0 }
        }
        var out: [EmailMessage] = []
        for m in heads.stableSorted(by: { $0["receivedDateTime"].string > $1["receivedDateTime"].string }).prefix(depth.maxMessages) {
            guard let date = Self.day(m["receivedDateTime"].string) else { continue }
            let id = m["id"].string
            out.append(EmailMessage(id: id, from: Self.from(m), subject: m["subject"].string, date: date, body: try await body(id)))
        }
        DebugLog.log("outlook trip search folder -> scanned \(scanned), \(out.count) kept, keyword=\(k.isEmpty ? "-" : "\"\(k)\"")")
        return out
    }
}
