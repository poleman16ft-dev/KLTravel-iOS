import Foundation
import XCTest
@testable import KLTravelCore

/// Answers with the given replies in order (the last one repeats), like ClientsTest's FakeTransport.
final class SeqTransport: Transport, @unchecked Sendable {
    let replies: [HttpResult]
    var requests: [(method: String, url: String, headers: [String: String], body: String?)] = []
    init(_ r: HttpResult...) { replies = r }
    func send(_ method: String, _ url: String, headers: [String: String], body: String?) async throws -> HttpResult {
        requests.append((method, url, headers, body))
        return replies[min(requests.count - 1, replies.count - 1)]
    }
    func json(_ i: Int) -> J { J.parse(requests[i].body ?? "") }
}

/// Port of planner/ClientsTest's SheetClient cases.
final class SheetClientTests: XCTestCase {
    func ok(_ s: String) -> HttpResult { HttpResult(200, s) }
    func meta(_ tabs: [String]) -> String { "{\"properties\":{\"title\":\"Trip\"},\"sheets\":[" + tabs.map { "{\"properties\":{\"title\":\"\($0)\"}}" }.joined(separator: ",") + "]}" }
    func rows(_ r: [[String]]) -> String {
        func q(_ s: String) -> String { String(data: try! JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)!.dropFirst().dropLast().description }
        return "{\"sheets\":[{\"data\":[{\"rowData\":[" + r.map { "{\"values\":[" + $0.map { "{\"formattedValue\":\(q($0))}" }.joined(separator: ",") + "]}" }.joined(separator: ",") + "]}]}]}"
    }
    let eventRow = ["2026-09-25", "4:25 PM", "5:50 PM", "Flight", "Southwest WN1934 - CMH > DAL", "John Glenn Columbus Intl (CMH)",
                    "John Glenn Columbus Intl", "WN1934", "ABC123", "118.09", "", "Confirmation note", "Luis 12A", "Boeing 737-800", "Economy"]
    func client(_ t: SeqTransport) -> SheetClient { SheetClient(t) { "tok" } }

    func testAppendSendsDateSerialAndCostNumber() async throws {
        let t = SeqTransport(ok(meta(["Events", "Lodging"])), ok(rows([SheetClient.EVENT_HEADERS])), ok("{\"updates\":{\"updatedRange\":\"Events!A2:O2\"}}"))
        let r = try await client(t).append("SHEET1", "Events", [eventRow])
        XCTAssertEqual(r, AppendResult(appended: 1, skippedDuplicates: 0, firstRow: 2))
        let req = t.requests[2]
        XCTAssertEqual(req.method, "POST"); XCTAssertTrue(req.url.contains("/spreadsheets/SHEET1/values/Events%21A1:append"), req.url)
        XCTAssertEqual(req.headers["Authorization"], "Bearer tok")
        let sent = t.json(2)["values"][0]
        XCTAssertEqual(sent[0].double, 46290); XCTAssertEqual(sent[7].string, "WN1934"); XCTAssertEqual(sent[9].double, 118.09)
    }

    func testDuplicatesAreSkippedWithoutWriting() async throws {
        let t = SeqTransport(ok(meta(["Events", "Lodging"])), ok(rows([SheetClient.EVENT_HEADERS, eventRow + ["", "", ""]])))
        let r = try await client(t).append("SHEET1", "Events", [eventRow])
        XCTAssertEqual(r.skippedDuplicates, 1); XCTAssertEqual(t.requests.count, 2)
    }

    func testOldLodgingHeadersAreUpgraded() async throws {
        let row = ["Hotel Indigo", "1933 Main St", "2026-09-25", "3:00 PM", "2026-09-27", "11:00 AM", "CONF1", "555-1234", "118.09", "note", "", "Hotel"]
        let t = SeqTransport(ok(meta(["Events", "Lodging"])), ok(rows([SheetClient.LODGING_HEADERS_V1])), ok("{}"), ok("{}"), ok("{}"),
                             ok("{\"updates\":{\"updatedRange\":\"Lodging!A2:L2\"}}"))
        let r = try await client(t).append("SHEET1", "Lodging", [row])
        XCTAssertEqual(r.appended, 1)
        XCTAssertTrue(t.requests[2].url.contains("K1")); XCTAssertEqual(t.json(2)["values"][0][0].string, "Website")
        XCTAssertTrue(t.requests[3].url.contains("L1")); XCTAssertEqual(t.json(3)["values"][0][0].string, "Type")
        XCTAssertEqual(t.json(4)["values"][0].array.map { $0.string }, ["Currency", "Paid"])
    }

    func testLegacyTypeAtKMovesToL() async throws {
        let existing = ["Holiday Inn Cebu City", "Lot 5, Cebu City", "2027-03-12", "3:00 PM", "2027-03-15", "12:00 PM", "48062006", "", "263.20", "", "Hotel"]
        let t = SeqTransport(ok(meta(["Events", "Lodging"])), ok(rows([SheetClient.LODGING_HEADERS_V1 + ["Type"], existing])), ok("{}"), ok("{}"),
                             ok("{\"updates\":{\"updatedRange\":\"Lodging!A3:L3\"}}"))
        _ = try await client(t).append("SHEET1", "Lodging", [["New", "", "2026-09-25", "", "2026-09-27", "", "C2"]])
        let v = t.json(2)["values"]
        XCTAssertTrue(t.requests[2].url.contains("K1") && t.requests[2].url.contains("L2"))
        XCTAssertEqual(v[0].array.map { $0.string }, ["Website", "Type"]); XCTAssertEqual(v[1].array.map { $0.string }, ["", "Hotel"])
    }

    func testFixStructureReordersByLabel() async throws {
        let header = ["Address", "Lodging Name"] + Array(SheetClient.LODGING_HEADERS.dropFirst(2))
        let row = ["1933 Main St", "Hotel Indigo", "2026-09-25", "3:00 PM", "2026-09-27", "11:00 AM", "CONF1", "555-1234", "118.09", "note", "", "Hotel"]
        let t = SeqTransport(ok(meta(["Events", "Lodging"])), ok(rows([header, row])), ok("{}"))
        let fix = try await client(t).fixStructure("SHEET1", "Lodging")
        XCTAssertTrue(fix.blockedByColumns.isEmpty); XCTAssertTrue(Set(fix.movedColumns).isSuperset(of: ["Lodging Name", "Address"]))
        let v = t.json(2)["values"]
        XCTAssertEqual(v[0][0].string, "Lodging Name"); XCTAssertEqual(v[1][0].string, "Hotel Indigo"); XCTAssertEqual(v[1][8].double, 118.09)
        XCTAssertEqual(v[1][2].double, 46290); XCTAssertEqual(v[1][4].double, 46292)
    }

    func testFixDateCellsAndHeaderMismatch() async throws {
        let m = "{\"properties\":{\"title\":\"Trip\"},\"sheets\":[{\"properties\":{\"title\":\"Events\",\"sheetId\":0}},{\"properties\":{\"title\":\"Lodging\",\"sheetId\":77}}]}"
        let lodging = [SheetClient.LODGING_HEADERS, ["MGM Grand", "", "46352", "3:00 PM", "46356", "11:00 AM"], ["Other", "", "2026-12-01", "", "2026-12-02"]]
        let t = SeqTransport(ok(m), ok(rows(lodging)), ok("{}"))
        let c = client(t)
        let (tt, rr) = try await c.rawRows("SHEET1", "Lodging")
        let n = try await c.fixDateCells("SHEET1", tt, "Lodging", rr)
        XCTAssertEqual(n, 2)
        let first = t.json(2)["requests"][0]["repeatCell"]
        XCTAssertEqual(first["range"]["sheetId"].int, 77); XCTAssertEqual(first["cell"]["userEnteredValue"]["numberValue"].double, 46352)

        let bad = SeqTransport(ok(meta(["Events", "Lodging"])), ok(rows([["Date", "When"]])))
        do { _ = try await client(bad).validate("S"); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("column 2 should be \"Start Time\" but is \"When\"")) }
        let notJson = SeqTransport(HttpResult(200, "<html>blocked</html>"))
        do { _ = try await client(notJson).ping(); XCTFail() } catch { XCTAssertTrue("\(error)".contains("unreadable")) }
        let denied = SeqTransport(HttpResult(403, "{\"error\":{\"message\":\"nope\"}}"))
        do { _ = try await client(denied).ping(); XCTFail() } catch { XCTAssertTrue(error.localizedDescription.contains("doesn't have access"), error.localizedDescription) }
        XCTAssertEqual(SheetClient.colLetter(28), "AB"); XCTAssertEqual(SheetClient.parseFirstRow("'My Tab'!A5:O6"), 5)
    }
}
