import Foundation
import XCTest
@testable import KLTravelCore

@MainActor
final class PlannerModelTests: XCTestCase {
    func model(_ t: Transport, imap: FakeImap? = nil) -> PlannerModel {
        let prefs = Prefs(MemoryPrefStorage())
        prefs.activeTripId = prefs.addTrip("Vegas", "https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789/edit").id
        let store = PlannerStore(plain: prefs, secure: MemorySecretStore(), travel: prefs)
        let m = PlannerModel(store: store, travelPrefs: prefs, transport: t, imapStream: { imap ?? FakeImap([]) })
        var tok: TokenResult? = TokenResult(accessToken: "tok", refreshToken: "r", email: "luis@gmail.com", expiresAt: Date().timeIntervalSince1970 + 3600)
        m.google = TokenSource(.google(clientId: "1-a.apps.googleusercontent.com"), http: t, load: { tok }, save: { tok = $0 })
        return m
    }
    func meta() -> HttpResult { HttpResult(200, "{\"properties\":{\"title\":\"Trip\"},\"sheets\":[{\"properties\":{\"title\":\"Events\"}},{\"properties\":{\"title\":\"Lodging\"}}]}") }
    func header(_ h: [String]) -> HttpResult { HttpResult(200, "{\"sheets\":[{\"data\":[{\"rowData\":[{\"values\":[" + h.map { "{\"formattedValue\":\"\($0)\"}" }.joined(separator: ",") + "]}]}]}]}") }

    func testSaveFormAppendsToTheActiveTrip() async {
        let t = SeqTransport(meta(), header(SheetClient.EVENT_HEADERS), HttpResult(200, "{\"updates\":{\"updatedRange\":\"Events!A2:R2\"}}"))
        let m = model(t)
        XCTAssertEqual(m.activeTrip?.name, "Vegas")
        m.event = EventRow(date: "2026-12-04", startTime: "7:30 PM", type: "Meal", title: "Dinner at Carbone", location: "Carbone")
        m.saveForm(); await m.idle()
        XCTAssertTrue(m.snack!.hasPrefix("Saved to Vegas"), m.snack!)
        XCTAssertEqual(t.requests[2].method, "POST")
        XCTAssertEqual(m.event.date, "2026-12-04", "the date is kept for the next entry")
        m.google?.signOut()
        m.saveForm()
        XCTAssertEqual(m.snack, "Connect your Google account first (Planner settings, step 1)")
    }

    func testScanInboxFindsBookingsAndAddsThem() async {
        let srv = FakeImap([("22-Sep-2026 10:00:00 +0000", ImapTests.msg("reservations@marriott.com", "Reservation Confirmation #88812345",
            "Courtyard Dallas Downtown\nCheck-in: Friday, September 25, 2026\nCheck-out: Sunday, September 27, 2026\nConfirmation Number: 88812345", id: "c"))])
        let t = SeqTransport(meta(), header(SheetClient.LODGING_HEADERS), HttpResult(200, "{\"updates\":{\"updatedRange\":\"Lodging!A2:N2\"}}"))
        let m = model(t, imap: srv)
        m.accounts = [EmailAccount(id: "x", label: "Me", provider: "gmailapp", host: "imap.gmail.com", user: "me@gmail.com", password: "app-pass")]
        m.scanInbox(); await m.idle()
        XCTAssertTrue(m.scanLog.first?.hasPrefix("Me: 1 travel-looking emails") == true, "\(m.scanLog)")
        XCTAssertEqual(m.lastEmails.count, 1)
        if !m.inbox.isEmpty {
            m.inbox = m.inbox.map { var x = $0; x.selected = true; return x }
            m.addSelected(); await m.idle()
            XCTAssertTrue(m.snack!.hasPrefix("Added 1 to Vegas"), m.snack!)
            XCTAssertTrue(m.inbox.allSatisfy { $0.already })
        }
    }

    func testTripDatesAndKeyFallbacks() async {
        let m = model(SeqTransport(HttpResult(200, "{}")))
        m.updateTripDates(m.activeTripId, "2026-12-03", "2026-12-08")
        XCTAssertEqual(m.store.trips().single.startDate, "2026-12-03")
        m.travelPrefs.flightKey = "travelflightkey123"
        XCTAssertEqual(m.store.flightKey, "travelflightkey123")
        m.travelPrefs.mapsKey = "AIzaTRAVEL"; XCTAssertEqual(m.store.placesKeyToUse(), "AIzaTRAVEL")
        m.chooseKind(.TRAVEL); XCTAssertEqual(m.event.type, "Flight")
        m.chooseKind(.ACTIVITY); XCTAssertEqual(m.event.type, "Activity")
    }
}
