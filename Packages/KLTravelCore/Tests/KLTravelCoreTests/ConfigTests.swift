import Foundation
import XCTest
@testable import KLTravelCore

final class ConfigTests: XCTestCase {
    func testMasterConfigWritesNeverOverwrite() {
        let known = MasterConfig.known(email: "t@example.com", packageName: "com.kl.travel", sha1: "", mapsKey: "AIzaKEY", flightProvider: "aerodatabox",
                                       flightKey: "", version: "5.15.0")
        XCTAssertFalse(known.contains { $0.0 == MasterConfig.FLIGHT_PROVIDER || $0.0 == MasterConfig.SHA1_KEY })
        let w = MasterConfig.tabWrites("KL Travel", [], known)
        XCTAssertEqual(w[0].0, "'KL Travel'!A1:B1"); XCTAssertEqual(w[1].0, "'KL Travel'!A2:B2")
        let w2 = MasterConfig.tabWrites("KL Travel", [["Setting", "Value"], ["api_key", "AIzaMINE"], ["version", ""]], known)
        XCTAssertFalse(w2.contains { $0.1.contains("AIzaKEY") && $0.0.contains("B2") })
        XCTAssertTrue(w2.contains { $0.0 == "'KL Travel'!B3" && $0.1 == ["5.15.0"] })
        let p = MasterConfig.projectsWrites([MasterConfig.PROJECTS_HEADERS, ["KL Travel", "com.kl.travel", "5.14.1", "05:96", "", "kl", "Production", "notes"]],
                                            packageName: "com.kl.travel", version: "5.15.0", sha1: "", projectId: "")
        XCTAssertEqual(p.map { $0.0 }, ["Projects!C2", "Projects!E2"])
        XCTAssertTrue(MasterConfig.newer("5.10.0", "5.9.9")); XCTAssertFalse(MasterConfig.newer("5.6", "5.6.0"))
        XCTAssertEqual(MasterConfig.quote("King's"), "'King''s'")
        var mk = ""
        let changed = MasterConfig.applyToApp(["api_key": "AIzaSHEET"], [.init("api_key", "Google Maps key", mk, valid: { $0.hasPrefix("AIza") }, apply: { mk = $0 })], overwrite: false)
        XCTAssertEqual(changed, ["Google Maps key"]); XCTAssertEqual(mk, "AIzaSHEET")
        XCTAssertTrue(MasterConfig.explain(403, "", api: "Sheets", email: "a@b.c").contains("isn't shared with a@b.c"))
        XCTAssertTrue(MasterConfig.explain(403, "SERVICE_DISABLED", api: "Drive", email: "").contains("Google Drive API isn't turned on"))
    }

    func testBackupRoundTripAndAndroidFile() throws {
        let enc = Backup.encode(["mapsKey": .s("AIza"), "alertsEnabled": .b(true), "flightCap": .i(40), "activeTrip": .l(3), "weatherCache": .s("x")],
                                [ExpenseEntity(date: "2027-01-02", category: "Food", amount: 12.5, note: "n", tripId: 3, currency: "PHP", originalAmount: 700, paidBy: "Ana")],
                                appVersion: "5.15.0")
        let b = try Backup.decode(enc)
        XCTAssertEqual(b.prefs, ["mapsKey": .s("AIza"), "alertsEnabled": .b(true), "flightCap": .i(40), "activeTrip": .l(3)])
        XCTAssertEqual(b.expenses.single.originalAmount, 700); XCTAssertEqual(b.expenses.single.tripId, 3)
        let android = """
        {"app":"KLTravel","format":1,"appVersion":"5.15.0","prefs":{"cardShowCost":{"t":"b","v":false},"mode_e1":{"t":"s","v":"WALK"}},
         "expenses":[{"date":"2027-01-02","category":"Food","amount":3,"note":"","tripId":1,"currency":"","originalAmount":0,"paidBy":""}]}
        """
        let a = try Backup.decode(android)
        XCTAssertEqual(a.prefs["cardShowCost"], .b(false)); XCTAssertEqual(a.prefs["mode_e1"], .s("WALK")); XCTAssertEqual(a.expenses.single.currency, "USD")
        XCTAssertThrowsError(try Backup.decode("{\"app\":\"Other\"}"))
        XCTAssertThrowsError(try Backup.decode("{\"app\":\"KLTravel\",\"format\":9}")) { XCTAssertTrue("\($0)".contains("newer")) }
    }

    func testHotelsAndKeys() {
        XCTAssertEqual(TravelHotels.forHotel("Courtyard by Marriott Dallas").name, "Marriott")
        XCTAssertEqual(TravelHotels.forHotel("Solaire Resort").url, "https://www.google.com/search?q=Solaire%20Resort%20manage%20reservation")
        XCTAssertEqual(TravelHotels.forHotel("Casa", website: "casa.ph").url, "https://casa.ph")
        XCTAssertEqual(TravelHotels.forHotel("The Peninsula Manila").name, "The Peninsula Hotels")
        XCTAssertTrue(MapsKey.isWellFormed(" AIzaSyA1b2C3d4E5f6G7h8I9j0 ")); XCTAssertFalse(MapsKey.isWellFormed("short"))
        XCTAssertTrue(NetRetry.isBlip(URLError(.timedOut))); XCTAssertFalse(NetRetry.isBlip(URLError(.badServerResponse)))
        XCTAssertTrue(NetRetry.explain(URLError(.cannotFindHost), host: "imap.gmail.com").hasPrefix("Couldn't reach imap.gmail.com"))
    }

    func testRetryRunsThreeTimes() async throws {
        NetRetry.sleep = { _ in }
        var n = 0
        let v = try await NetRetry.run("x") { n += 1; if n < 3 { throw URLError(.networkConnectionLost) }; return 7 }
        XCTAssertEqual(v, 7); XCTAssertEqual(n, 3)
    }
}
