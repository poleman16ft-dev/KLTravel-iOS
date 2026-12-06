import Foundation

// Port of planner/net/ImapClient.kt without JavaMail: a small read-only IMAP4rev1 client (LOGIN, LIST, EXAMINE,
// SEARCH, FETCH with BODY.PEEK so nothing is marked read) and a MIME reader for the message text.
// The socket is supplied by the app (Network framework TLS); tests use a scripted fake.

public protocol ImapStream: AnyObject, Sendable {
    func open(host: String, port: Int, tls: Bool) async throws
    func write(_ data: Data) async throws
    /// Some bytes; empty means the server closed the connection.
    func read() async throws -> Data
    func close()
}

/// One server response line, with any {n} literals it carried.
struct ImapLine { var text: String; var literals: [Data] }

final class ImapSession: @unchecked Sendable {
    let s: ImapStream
    var buf = Data()
    var tagN = 0
    init(_ s: ImapStream) { self.s = s }

    func fill() async throws { let d = try await s.read(); if d.isEmpty { throw MailException("The mail server closed the connection.") }; buf.append(d) }
    func readRawLine() async throws -> Data {
        while true {
            if let r = buf.range(of: Data([13, 10])) { let line = buf.subdata(in: buf.startIndex..<r.lowerBound); buf.removeSubrange(buf.startIndex..<r.upperBound); return line }
            try await fill()
        }
    }
    func readBytes(_ n: Int) async throws -> Data {
        while buf.count < n { try await fill() }
        let d = buf.prefix(n); buf.removeFirst(n); return Data(d)
    }
    static let LIT = Rx("\\{(\\d+)\\+?\\}$")
    func readLine() async throws -> ImapLine {
        var text = "", lits: [Data] = []
        while true {
            let raw = String(decoding: try await readRawLine(), as: UTF8.self)
            if let m = Self.LIT.find(raw) {
                text += raw.utf16Sub(0, m.start) + "\u{0}\(lits.count)\u{0}"
                lits.append(try await readBytes(Int(m.group(1))!))
            } else { text += raw; return ImapLine(text: text, literals: lits) }
        }
    }
    /// Sends a command and collects the untagged lines until its tagged answer. Throws on NO/BAD.
    func command(_ cmd: String, hideArgs: Bool = false) async throws -> [ImapLine] {
        tagN += 1
        let tag = "A\(tagN)"
        try await s.write(Data("\(tag) \(cmd)\r\n".utf8))
        var out: [ImapLine] = []
        while true {
            let l = try await readLine()
            if l.text.hasPrefix(tag + " ") {
                let rest = l.text.dropFirst(tag.count + 1)
                if rest.hasPrefix("OK") { return out }
                let shown = hideArgs ? (cmd.split(separator: " ").first.map(String.init) ?? cmd) : cmd.take(60)
                throw MailException("\(String(rest.dropFirst(rest.hasPrefix("NO") ? 3 : 4)).trimmed) (\(shown))")
            }
            if l.text.hasPrefix("+") { continue }
            out.append(l)
        }
    }
    func greeting() async throws { let l = try await readLine(); if !l.text.hasPrefix("* OK") && !l.text.hasPrefix("* PREAUTH") { throw MailException("Unexpected greeting: \(l.text.take(80))") } }
}

public enum Imap {
    /// IMAP quoted string.
    public static func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

    /// Modified UTF-7 (RFC 3501 5.1.3) folder names, both ways.
    public static func decodeFolder(_ s: String) -> String {
        var out = "", i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let dash = s[i...].firstIndex(of: "-") {
                let chunk = s[s.index(after: i)..<dash]
                if chunk.isEmpty { out += "&" } else {
                    var b64 = chunk.replacingOccurrences(of: ",", with: "/"); while b64.count % 4 != 0 { b64 += "=" }
                    if let d = Data(base64Encoded: b64), let t = String(data: d, encoding: .utf16BigEndian) { out += t }
                }
                i = s.index(after: dash)
            } else { out.append(s[i]); i = s.index(after: i) }
        }
        return out
    }
    public static func encodeFolder(_ s: String) -> String {
        var out = "", pending: [UInt16] = []
        func flush() {
            if pending.isEmpty { return }
            var bytes: [UInt8] = []; for u in pending { bytes.append(UInt8(u >> 8)); bytes.append(UInt8(u & 0xff)) }
            out += "&" + Data(bytes).base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "/", with: ",") + "-"
            pending = []
        }
        for ch in s.unicodeScalars {
            if ch.value >= 0x20 && ch.value <= 0x7e { flush(); out += ch == "&" ? "&-" : String(ch) } else { pending += Array(String(ch).utf16) }
        }
        flush(); return out
    }

    struct ListEntry { let attrs: [String], delim: String, name: String }
    static let LIST_RE = Rx("^\\* (?:LIST|XLIST) \\(([^)]*)\\) (NIL|\"(?:[^\"\\\\]|\\\\.)*\") (.*)$")
    static func parseList(_ l: ImapLine) -> ListEntry? {
        guard let m = LIST_RE.find(l.text) else { return nil }
        let attrs = m.group(1).split(separator: " ").map(String.init)
        let d = m.group(2) == "NIL" ? "" : String(m.group(2).dropFirst().dropLast()).replacingOccurrences(of: "\\\\", with: "\\")
        var raw = m.group(3).trimmed
        if raw.hasPrefix("\u{0}"), let i = Int(raw.dropFirst().prefix { $0 != "\u{0}" }), i < l.literals.count { raw = String(decoding: l.literals[i], as: UTF8.self) }
        else if raw.hasPrefix("\"") { raw = String(raw.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") }
        return ListEntry(attrs: attrs, delim: d, name: decodeFolder(raw))
    }

    struct Head { let seq: Int; let date: LocalDate?; let from: String; let subject: String; let messageId: String }
    static let FETCH_SEQ = Rx("^\\* (\\d+) FETCH"), INTERNALDATE = Rx("INTERNALDATE \"([^\"]+)\"")

    /// "17-Jul-2026 02:44:25 -0700" -> the day in [zone].
    public static func internalDate(_ s: String, zone: TimeZone = .current) -> LocalDate? {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "d-MMM-yyyy HH:mm:ss Z"
        guard let d = f.date(from: s.trimmed) else { return nil }
        return LocalDateTime.from(d, zone).date
    }
    static func parseHead(_ l: ImapLine) -> Head? {
        guard let m = FETCH_SEQ.find(l.text), let seq = Int(m.group(1)) else { return nil }
        let date = INTERNALDATE.find(l.text).flatMap { internalDate($0.group(1)) }
        let headers = l.literals.first.map { Mime.headers(Mime.text($0)) } ?? [:]
        return Head(seq: seq, date: date, from: Mime.address(headers["from"] ?? ""), subject: Mime.decodeWords(headers["subject"] ?? ""),
                    messageId: (headers["message-id"] ?? "").trimmed)
    }
}

public final class ImapClient: @unchecked Sendable {
    let makeStream: () -> ImapStream
    public init(makeStream: @escaping () -> ImapStream) { self.makeStream = makeStream }

    func connect(_ acc: EmailAccount) async throws -> ImapSession {
        let s = ImapSession(makeStream())
        do { try await s.s.open(host: acc.host, port: acc.port, tls: acc.ssl); try await s.greeting() }
        catch {
            DebugLog.log("imap connect \(acc.host) (\(acc.user)) -> failed: \(error.localizedDescription)")
            throw MailException("Could not connect to \(acc.host): \(error.localizedDescription)")
        }
        do { _ = try await s.command("LOGIN \(Imap.q(acc.user)) \(Imap.q(acc.password))", hideArgs: true) }
        catch {
            s.s.close()
            DebugLog.log("imap connect \(acc.host) (\(acc.user)) -> sign-in refused")
            throw MailException("Sign-in was refused. Check the user name and use an app password (not your normal password).")
        }
        DebugLog.log("imap connect \(acc.host) (\(acc.user)) -> ok")
        return s
    }
    func done(_ s: ImapSession) async { _ = try? await s.command("LOGOUT"); s.s.close() }

    func examine(_ s: ImapSession, _ folder: String) async throws -> Int {
        let lines: [ImapLine]
        do { lines = try await s.command("EXAMINE \(Imap.q(Imap.encodeFolder(folder)))") }
        catch { throw MailException("Folder \"\(folder)\" was not found on this account") }
        return lines.compactMap { l -> Int? in
            let p = l.text.split(separator: " ")
            return p.count >= 3 && p[2] == "EXISTS" ? Int(p[1]) : nil
        }.last ?? 0
    }

    func folders(_ s: ImapSession) async throws -> [Imap.ListEntry] {
        let all = try await s.command("LIST \"\" \"*\"").compactMap(Imap.parseList)
        let trash = Set(all.filter { e in e.attrs.contains { $0.equalsIgnoreCase("\\Trash") } || MailFilter.isDeletedName(e.name.split(separator: Character(e.delim.isEmpty ? "/" : e.delim)).last.map(String.init) ?? e.name) }.map { $0.name })
        return all.filter { e in
            !e.attrs.contains { $0.equalsIgnoreCase("\\Noselect") || $0.equalsIgnoreCase("\\NonExistent") } &&
                !trash.contains { t in e.name == t || e.name.hasPrefix(t + (e.delim.isEmpty ? "/" : e.delim)) }
        }
    }

    public func testConnection(_ acc: EmailAccount) async throws -> String {
        let s = try await connect(acc)
        let n = try await examine(s, acc.folder)
        await done(s)
        return "Connected. \(n) messages in \(acc.folder)."
    }

    public func listFolders(_ acc: EmailAccount) async throws -> [MailFolder] {
        let s = try await connect(acc)
        var names: [String] = []
        for e in try await folders(s) where !names.contains(e.name) { names.append(e.name) }
        await done(s)
        let sorted = names.filter { $0.equalsIgnoreCase("INBOX") } + names.filter { !$0.equalsIgnoreCase("INBOX") }.sorted { $0.lowercased() < $1.lowercased() }
        DebugLog.log("imap folders \(acc.host) (\(acc.user)) -> \(sorted.count)")
        return sorted.map { MailFolder($0, $0) }
    }

    static let HEAD_ITEMS = "(INTERNALDATE BODY.PEEK[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)])"

    func heads(_ s: ImapSession, _ set: String) async throws -> [Imap.Head] {
        try await s.command("FETCH \(set) \(Self.HEAD_ITEMS)").compactMap(Imap.parseHead)
    }
    func body(_ s: ImapSession, _ seq: Int) async throws -> String {
        let lines = try await s.command("FETCH \(seq) (BODY.PEEK[])")
        guard let lit = lines.first(where: { Imap.FETCH_SEQ.containsMatch(in: $0.text) && !$0.literals.isEmpty })?.literals.first else { return "" }
        return Mime.bodyOf(lit)
    }

    public func fetchCandidates(_ acc: EmailAccount, _ depth: SearchDepth, today: LocalDate = .now()) async throws -> [EmailMessage] {
        let s = try await connect(acc)
        let folderNames = depth.entire ? try await folders(s).map { $0.name } : [acc.folder]
        let cutoff = depth.sinceDays.map { today.minusDays($0) }
        var out: [EmailMessage] = [], seen = Set<String>(), scanned = 0
        for folder in folderNames {
            if out.count >= depth.maxMessages { break }
            let total: Int
            do { total = try await examine(s, folder) } catch {
                if !depth.entire { await done(s); throw error }
                DebugLog.log("imap fetch \(acc.host) -> skipped folder \(folder): \(error.localizedDescription)"); continue
            }
            if total == 0 { continue }
            let oldest = depth.scanLimit >= total ? 1 : total - depth.scanLimit + 1
            var hi = total
            while hi >= oldest && out.count < depth.maxMessages {
                let lo = max(oldest, hi - 199)
                let hs = try await heads(s, "\(lo):\(hi)").sorted { $0.seq > $1.seq }
                scanned += hs.count
                for h in hs {
                    if out.count >= depth.maxMessages { break }
                    guard let date = h.date else { continue }
                    if let c = cutoff, date < c { continue }
                    if !MailFilter.looksLikeTravel(h.from, h.subject) { continue }
                    let id = h.messageId.ifBlank("\(acc.id):\(folder):\(h.seq)")
                    if !seen.insert(id).inserted { continue }
                    out.append(EmailMessage(id: id, from: h.from, subject: h.subject, date: date, body: (try? await body(s, h.seq)) ?? ""))
                }
                hi = lo - 1
            }
        }
        await done(s)
        DebugLog.log("imap fetch \(acc.host) (\(acc.user)) -> scanned \(scanned) in \(folderNames.count) folder(s), \(out.count) travel-looking, window=\(depth.sinceDays.map { "\($0)d" } ?? "all time")")
        return out
    }

    public func fetchFolder(_ acc: EmailAccount, _ folderName: String, keyword: String, everyEmail: Bool, depth: SearchDepth = TripMailSearch.DEPTH) async throws -> [EmailMessage] {
        let s = try await connect(acc)
        let total = try await examine(s, folderName)
        let k = keyword.trimmed
        var checkHere = false
        var seqs: [Int] = []
        func newest() -> [Int] { total == 0 ? [] : Array(max(1, total - depth.scanLimit + 1)...total) }
        if k.isEmpty { seqs = newest() }
        else if k.unicodeScalars.allSatisfy({ $0.isASCII }) {
            do {
                let r = try await s.command("SEARCH OR SUBJECT \(Imap.q(k)) OR FROM \(Imap.q(k)) BODY \(Imap.q(k))")
                seqs = r.filter { $0.text.hasPrefix("* SEARCH") }.flatMap { $0.text.dropFirst(8).split(separator: " ").compactMap { Int($0) } }
            } catch {
                DebugLog.log("imap trip search \(acc.host): server search refused (\(error.localizedDescription.take(80))), checking the keyword on the phone")
                checkHere = true; seqs = newest()
            }
        } else { checkHere = true; seqs = newest() }
        var hs: [Imap.Head] = []
        for chunk in stride(from: 0, to: seqs.count, by: 200) {
            let part = seqs[chunk..<min(seqs.count, chunk + 200)]
            hs += try await heads(s, part.map(String.init).joined(separator: ","))
        }
        var out: [EmailMessage] = [], seen = Set<String>()
        for h in hs.stableSorted(by: { ($0.date ?? LocalDate(1, 1, 1)) > ($1.date ?? LocalDate(1, 1, 1)) || (($0.date == $1.date) && $0.seq > $1.seq) }) {
            if out.count >= depth.maxMessages { break }
            guard let date = h.date else { continue }
            if !everyEmail && !MailFilter.looksLikeTravel(h.from, h.subject) { continue }
            let id = h.messageId.ifBlank("\(acc.id):\(folderName):\(h.seq)")
            if !seen.insert(id).inserted { continue }
            let b = (try? await body(s, h.seq)) ?? ""
            if checkHere && !TripMailSearch.matches(k, from: h.from, subject: h.subject, body: b) { continue }
            out.append(EmailMessage(id: id, from: h.from, subject: h.subject, date: date, body: b))
        }
        await done(s)
        DebugLog.log("imap trip search \(acc.host) (\(acc.user)) folder=\(folderName) keyword=\(k.isEmpty ? "-" : "\"\(k)\"") -> \(seqs.count) matched, \(out.count) kept")
        return out
    }
}

// MARK: MIME

public enum Mime {
    public static func text(_ d: Data) -> String { String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self) }

    /// Header block -> lowercased name: unfolded value (first occurrence wins).
    public static func headers(_ block: String) -> [String: String] {
        var out: [String: String] = [:], cur: (String, String)? = nil
        func flush() { if let c = cur, out[c.0] == nil { out[c.0] = c.1 } }
        for line in block.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.isEmpty { break }
            if line.first == " " || line.first == "\t" { cur?.1 += " " + line.trimmed; continue }
            flush()
            guard let c = line.firstIndex(of: ":") else { cur = nil; continue }
            cur = (String(line[line.startIndex..<c]).trimmed.lowercased(), String(line[line.index(after: c)...]).trimmed)
        }
        flush(); return out
    }

    /// "=?UTF-8?B?...?=" / "=?iso-8859-1?Q?...?=" words (RFC 2047).
    static let WORD = Rx("=\\?([^?]+)\\?([BbQq])\\?([^?]*)\\?=")
    public static func decodeWords(_ s: String) -> String {
        let joined = Rx("\\?=\\s+=\\?").replace(s, "?==?")
        return WORD.replace(joined) { m in
            let cs = m.group(1), enc = m.group(2).uppercased(), body = m.group(3)
            let bytes: Data
            if enc == "B" { var b = body; while b.count % 4 != 0 { b += "=" }; bytes = Data(base64Encoded: b) ?? Data() }
            else { bytes = qp(body.replacingOccurrences(of: "_", with: " "), header: true) }
            return decode(bytes, charset: cs)
        }
    }

    /// The address out of "Name <a@b.c>", or the whole value.
    public static func address(_ v: String) -> String {
        if let m = Rx("<([^>]+)>").find(v) { return m.group(1).trimmed }
        return decodeWords(v).trimmed
    }

    static func param(_ header: String, _ name: String) -> String? {
        guard let m = Rx("(?i)(?:^|;)\\s*\(name)\\*?=\\s*(\"([^\"]*)\"|[^;\\s]+)").find(header) else { return nil }
        let v = m.group(2).isEmpty ? m.group(1) : m.group(2)
        return v.hasPrefix("\"") ? String(v.dropFirst().dropLast()) : v
    }

    public static func encoding(_ charset: String) -> String.Encoding {
        switch charset.lowercased().replacingOccurrences(of: "_", with: "-") {
        case "utf-8", "utf8": .utf8
        case "iso-8859-1", "latin1", "latin-1": .isoLatin1
        case "windows-1252", "cp1252": .windowsCP1252
        case "us-ascii", "ascii": .ascii
        case "iso-8859-2": .isoLatin2
        case "windows-1250": .windowsCP1250
        case "windows-1251": .windowsCP1251
        case "shift-jis", "shift_jis", "sjis": .shiftJIS
        case "iso-2022-jp": .iso2022JP
        case "euc-jp": .japaneseEUC
        case "utf-16": .utf16
        default: .utf8
        }
    }
    public static func decode(_ d: Data, charset: String) -> String {
        String(data: d, encoding: encoding(charset)) ?? String(data: d, encoding: .isoLatin1) ?? String(decoding: d, as: UTF8.self)
    }

    public static func qp(_ s: String, header: Bool = false) -> Data {
        let b = Array(s.utf8)
        var out = Data(), i = 0
        func hex(_ c: UInt8) -> UInt8? {
            switch c { case 48...57: return c - 48; case 65...70: return c - 55; case 97...102: return c - 87; default: return nil }
        }
        while i < b.count {
            guard b[i] == 61 else { out.append(b[i]); i += 1; continue }        // "="
            if i + 1 < b.count && (b[i + 1] == 13 || b[i + 1] == 10) {            // soft line break
                i += 1; if b[i] == 13 { i += 1 }; if i < b.count && b[i] == 10 { i += 1 }; continue
            }
            if i + 2 < b.count, let h = hex(b[i + 1]), let l = hex(b[i + 2]) { out.append(h << 4 | l); i += 3; continue }
            out.append(61); i += 1
        }
        return out
    }

    struct Part { let headers: [String: String]; let body: Data }
    static func split(_ raw: Data) -> Part {
        let crlf = raw.range(of: Data("\r\n\r\n".utf8)), lf = raw.range(of: Data("\n\n".utf8))
        let sep = [crlf, lf].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
        guard let sep else { return Part(headers: headers(text(raw)), body: Data()) }
        return Part(headers: headers(text(raw.subdata(in: raw.startIndex..<sep.lowerBound))), body: raw.subdata(in: sep.upperBound..<raw.endIndex))
    }

    static func decodedBody(_ p: Part) -> String {
        let cte = (p.headers["content-transfer-encoding"] ?? "").lowercased().trimmed
        let charset = param(p.headers["content-type"] ?? "", "charset") ?? "utf-8"
        let data: Data
        switch cte {
        case "base64": data = Data(base64Encoded: String(decoding: p.body, as: UTF8.self).components(separatedBy: .whitespacesAndNewlines).joined()) ?? Data()
        case "quoted-printable": data = qp(String(decoding: p.body, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "=\n", with: ""))
        default: data = p.body
        }
        return decode(data, charset: charset)
    }

    static func findText(_ p: Part, _ mime: String) -> String? {
        let ct = (p.headers["content-type"] ?? "text/plain").lowercased()
        let type = ct.substringBefore(";").trimmed
        if (p.headers["content-disposition"] ?? "").lowercased().hasPrefix("attachment") { return nil }
        if type == mime { return decodedBody(p) }
        if type.hasPrefix("multipart/"), let boundary = param(p.headers["content-type"] ?? "", "boundary") {
            for sub in parts(p.body, boundary) { if let t = findText(split(sub), mime) { return t } }
        }
        if type == "message/rfc822" { return findText(split(p.body), mime) }
        return nil
    }

    static func parts(_ body: Data, _ boundary: String) -> [Data] {
        let delim = Data("--\(boundary)".utf8)
        var out: [Data] = [], search = body.startIndex, start: Data.Index? = nil
        while let r = body.range(of: delim, in: search..<body.endIndex) {
            if let s = start {
                var end = r.lowerBound
                if end > s, body[body.index(before: end)] == 10 { end = body.index(before: end); if end > s, body[body.index(before: end)] == 13 { end = body.index(before: end) } }
                out.append(body.subdata(in: s..<end))
            }
            var after = r.upperBound
            if after + 1 < body.endIndex, body[after] == 45, body[after + 1] == 45 { return out }   // closing "--"
            while after < body.endIndex, body[after] != 10 { after += 1 }
            start = after < body.endIndex ? body.index(after: after) : body.endIndex
            search = start!
        }
        if let s = start, s < body.endIndex { out.append(body.subdata(in: s..<body.endIndex)) }
        return out
    }

    /// The readable text of a whole raw message: text/plain if there is one, else the HTML turned into text.
    public static func bodyOf(_ raw: Data) -> String {
        let p = split(raw)
        if let plain = findText(p, "text/plain"), plain.isNotBlank { return plain }
        guard let html = findText(p, "text/html") else { return "" }
        return TextClean.htmlToText(html)
    }
}
