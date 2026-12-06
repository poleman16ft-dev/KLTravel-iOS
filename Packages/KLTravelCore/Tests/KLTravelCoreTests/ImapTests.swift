import Foundation
import XCTest
@testable import KLTravelCore

/// A tiny scripted IMAP server: one mailbox of raw messages, answers in small chunks to exercise buffering.
final class FakeImap: ImapStream, @unchecked Sendable {
    var messages: [(date: String, raw: String)]
    var password = "app-pass"
    var commands: [String] = []
    var out = Data()
    var refuseSearch = false
    init(_ m: [(String, String)]) { messages = m.map { (date: $0.0, raw: $0.1) } }
    func open(host: String, port: Int, tls: Bool) async throws { if port == 31999 { throw URLError(.cannotConnectToHost) }; out.append(Data("* OK ready\r\n".utf8)) }
    func close() {}
    func read() async throws -> Data { let n = min(7, out.count); let d = out.prefix(n); out.removeFirst(n); return Data(d) }
    func say(_ s: String) { out.append(Data(s.utf8)) }
    func lit(_ s: String) -> String { "{\(s.utf8.count)}\r\n\(s)" }
    func write(_ data: Data) async throws {
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        commands.append(line)
        let parts = line.split(separator: " ", maxSplits: 2).map(String.init)
        let tag = parts[0], cmd = parts[1].uppercased(), arg = parts.count > 2 ? parts[2] : ""
        switch cmd {
        case "LOGIN": say(arg.contains(password) ? "\(tag) OK logged in\r\n" : "\(tag) NO [AUTHENTICATIONFAILED] Invalid credentials\r\n")
        case "LIST":
            say("* LIST (\\HasNoChildren) \"/\" \"INBOX\"\r\n* LIST (\\HasNoChildren \\Trash) \"/\" \"[Gmail]/Trash\"\r\n* LIST (\\Noselect) \"/\" \"[Gmail]\"\r\n")
            say("* LIST (\\HasNoChildren) \"/\" \"Travel/Lisbon &AOk-t&AOk-\"\r\n* LIST () \"/\" Archive\r\n\(tag) OK\r\n")
        case "EXAMINE": say(arg.contains("Nope") ? "\(tag) NO no such folder\r\n" : "* \(messages.count) EXISTS\r\n\(tag) OK [READ-ONLY]\r\n")
        case "SEARCH":
            if refuseSearch { say("\(tag) BAD not supported\r\n"); return }
            let k = arg.components(separatedBy: "\"")[1].lowercased()
            let hits = messages.indices.filter { messages[$0].raw.lowercased().contains(k) }.map { String($0 + 1) }
            say("* SEARCH \(hits.joined(separator: " "))\r\n\(tag) OK\r\n")
        case "FETCH":
            let set = arg.split(separator: " ")[0]
            var seqs: [Int] = []
            for p in set.split(separator: ",") {
                let r = p.split(separator: ":").compactMap { Int($0) }
                seqs += r.count == 2 ? Array(r[0]...r[1]) : r
            }
            for n in seqs where n >= 1 && n <= messages.count {
                let m = messages[n - 1]
                if arg.contains("HEADER.FIELDS") {
                    let head = String(m.raw.components(separatedBy: "\r\n\r\n")[0]) + "\r\n\r\n"
                    say("* \(n) FETCH (INTERNALDATE \"\(m.date)\" BODY[HEADER.FIELDS (FROM SUBJECT DATE MESSAGE-ID)] \(lit(head)))\r\n")
                } else { say("* \(n) FETCH (BODY[] \(lit(m.raw)))\r\n") }
            }
            say("\(tag) OK\r\n")
        case "LOGOUT": say("* BYE\r\n\(tag) OK\r\n")
        default: say("\(tag) BAD\r\n")
        }
    }
}

final class ImapTests: XCTestCase {
    static func msg(_ from: String, _ subject: String, _ body: String, id: String) -> String {
        "From: \(from)\r\nSubject: \(subject)\r\nMessage-ID: <\(id)>\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n\(body)"
    }
    let html = "From: \"OpenTable\" <no-reply@opentable.com>\r\nSubject: =?UTF-8?Q?Your_reservation_confirmation_=E2=80=94_Copper?=\r\n" +
        "Message-ID: <ot1>\r\nMIME-Version: 1.0\r\nContent-Type: multipart/alternative; boundary=\"b1\"\r\n\r\n--b1\r\nContent-Type: text/html; charset=\"utf-8\"\r\n" +
        "Content-Transfer-Encoding: quoted-printable\r\n\r\n<p>Table for 4 =E2=80=94 Copper Creek</p><p>Sat, Sep 26=\r\n, 2026</p>\r\n--b1--\r\n"
    func server() -> FakeImap {
        FakeImap([("20-Sep-2026 10:00:00 +0000", Self.msg("friend@example.com", "Dinner Friday?", "hi", id: "a")),
                  ("21-Sep-2026 10:00:00 +0000", Self.msg("IHGOneRewards@mc.ihg.com", "Destination Deals inside", "sale", id: "b")),
                  ("22-Sep-2026 10:00:00 +0000", Self.msg("reservations@marriott.com", "Reservation Confirmation #88812345", "Courtyard Dallas Downtown", id: "c")),
                  ("23-Sep-2026 10:00:00 +0000", html)])
    }
    let acc = EmailAccount(id: "x", label: "Me", provider: "gmailapp", host: "imap.gmail.com", user: "me@gmail.com", password: "app-pass")

    func testFetchesOnlyTravelMailNewestFirstAndNeverMarksRead() async throws {
        let srv = server()
        let c = ImapClient { srv }
        let msgs = try await c.fetchCandidates(acc, .DEFAULT, today: d(2026, 9, 30))
        XCTAssertEqual(msgs.map { $0.id }, ["<ot1>", "<c>"])
        XCTAssertEqual(msgs[0].subject, "Your reservation confirmation — Copper")
        XCTAssertEqual(msgs[0].from, "no-reply@opentable.com")
        XCTAssertTrue(msgs[0].body.contains("Table for 4 — Copper Creek"), msgs[0].body)
        XCTAssertTrue(msgs[0].body.contains("Sep 26, 2026"), msgs[0].body)
        XCTAssertEqual(msgs[1].body, "Courtyard Dallas Downtown")
        XCTAssertTrue(srv.commands.allSatisfy { !$0.contains("SELECT") && !$0.contains("STORE") && ($0.contains("FETCH") ? $0.contains("PEEK") : true) })
        let none = try await c.fetchCandidates(acc, SearchDepth(1, 60, 600), today: d(2026, 9, 30))
        XCTAssertTrue(none.isEmpty)
        let two = try await c.fetchCandidates(acc, SearchDepth(120, 1, 600), today: d(2026, 9, 30))
        XCTAssertEqual(two.count, 1)
    }

    func testSignInErrorsAndFolders() async throws {
        let srv = server()
        let c = ImapClient { srv }
        let ok = try await c.testConnection(acc); XCTAssertTrue(ok.hasPrefix("Connected. 4 messages"))
        var bad = acc; bad.password = "wrong"
        do { _ = try await c.testConnection(bad); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("app password")) }
        XCTAssertFalse(srv.commands.contains { $0.contains("wrong") && $0.contains("LOGIN") == false })
        var nope = acc; nope.folder = "Nope"
        do { _ = try await c.testConnection(nope); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("Nope")) }
        var port = acc; port.port = 31999
        do { _ = try await c.testConnection(port); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("Could not connect")) }
        let folders = try await c.listFolders(acc).map { $0.name }
        XCTAssertEqual(folders, ["INBOX", "Archive", "Travel/Lisbon été"])
        XCTAssertEqual(Imap.encodeFolder("Travel/Lisbon été"), "Travel/Lisbon &AOk-t&AOk-")
    }

    func testTripSearchByKeywordAndFallback() async throws {
        let srv = server()
        let c = ImapClient { srv }
        let r = try await c.fetchFolder(acc, "INBOX", keyword: "copper", everyEmail: true)
        XCTAssertEqual(r.map { $0.id }, ["<ot1>"])
        srv.refuseSearch = true
        let r2 = try await c.fetchFolder(acc, "INBOX", keyword: "courtyard", everyEmail: true)
        XCTAssertEqual(r2.map { $0.id }, ["<c>"])
        let all = try await c.fetchFolder(acc, "INBOX", keyword: "", everyEmail: false)
        XCTAssertEqual(all.map { $0.id }, ["<ot1>", "<c>"])
    }

    func testFilterRulesAndMime() {
        XCTAssertTrue(MailFilter.looksLikeTravel("no-reply@opentable.com", "Your reservation confirmation for X"))
        XCTAssertTrue(MailFilter.looksLikeTravel("someone@random.com", "Your itinerary receipt"))
        XCTAssertTrue(MailFilter.looksLikeTravel("mail@southwest.com", "Thanks for flying"))
        XCTAssertFalse(MailFilter.looksLikeTravel("friend@example.com", "Lunch?"))
        XCTAssertFalse(MailFilter.looksLikeTravel("IHGOneRewards@mc.ihg.com", "Your points won't redeem themselves"))
        XCTAssertEqual(Mime.decodeWords("=?utf-8?B?SG90ZWwgw6k=?= =?utf-8?B?IHN0YXk=?="), "Hotel é stay")
        let b64 = "Subject: x\r\nContent-Type: multipart/mixed; boundary=XX\r\n\r\n--XX\r\nContent-Type: text/plain; charset=iso-8859-1\r\nContent-Transfer-Encoding: base64\r\n\r\nQ2Fm6Q==\r\n--XX\r\nContent-Type: text/plain\r\nContent-Disposition: attachment\r\n\r\nnope\r\n--XX--"
        XCTAssertEqual(Mime.bodyOf(Data(b64.utf8)), "Café")
        XCTAssertEqual(Imap.internalDate("01-Oct-2026 01:30:00 +0000", zone: TimeZone(identifier: "America/Chicago")!), d(2026, 9, 30))
    }

    func testTripMailSearchHelpers() {
        let s = TripMailSearch(accountId: "a", folderId: "f1", folderName: "Phil vaca", keyword: "PAL")
        XCTAssertEqual(TripMailSearch.decode(s.encode()), s)
        XCTAssertNil(TripMailSearch.decode("nope"))
        XCTAssertTrue(TripMailSearch.matches("pal", from: "x", subject: "Your PAL booking", body: ""))
        XCTAssertEqual(SearchDepth.of(120, 60), SearchDepth(120, 60, 600))
    }
}
