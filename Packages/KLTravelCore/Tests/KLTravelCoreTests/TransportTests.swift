import Foundation
import XCTest
@testable import KLTravelCore

/// Port of TransportImagesLogicTest, SeatTest (airline links) and ConfirmShotsTest (keys).
final class TransportTests: XCTestCase {
    func tFlight(_ no: String, _ aircraft: String = "", title: String? = nil) -> TripItem {
        TripItem(id: "f\(no)", kind: .FLIGHT, type: "Flight", title: title ?? "\(no) - DFW > TPE", location: "", address: "", date: d(2027, 2, 20),
                 start: dt(2027, 2, 20, 10, 0), end: nil, flight: no, confirmation: "", phone: "", cost: nil, transport: "", notes: "", aircraft: aircraft)
    }
    func tEvent(_ type: String, _ title: String, _ transport: String = "") -> TripItem {
        TripItem(id: "e1", kind: .EVENT, type: type, title: title, location: "", address: "", date: d(2027, 2, 20), start: nil, end: nil,
                 flight: "", confirmation: "", phone: "", cost: nil, transport: transport, notes: "")
    }
    func steps(_ s: TransportImages.Source) -> [TransportImages.Step] { if case .search(let p) = s { return p.steps }; XCTFail("not a search: \(s)"); return [] }

    func testFlights() {
        let s = steps(TransportImages.forItem(tFlight("BR49", "Boeing 787-9")))
        XCTAssertEqual(s[0].query, "EVA Air Boeing 787-9"); XCTAssertEqual(s[0].must, ["evaair", "7879"])
        XCTAssertTrue(s.contains { $0.query == "EVA Air 787" }); XCTAssertEqual(s.last?.label, "EVA Air aircraft (example)")
        XCTAssertEqual(steps(TransportImages.forItem(tFlight("DG6559"))).single.query, "Cebgo aircraft")
        let live = steps(TransportImages.forItem(tFlight("DG6559"), livePlane: "ATR 72-600"))
        XCTAssertEqual(live[0].query, "Cebgo ATR 72-600"); XCTAssertTrue(live[0].must.contains("atr72600"))
        XCTAssertTrue(steps(TransportImages.forItem(tFlight("BR49", "Boeing 787-9"), livePlane: "Airbus A330-300"))[0].query.contains("787"))
        XCTAssertEqual(steps(TransportImages.forItem(tFlight("PR2001", "De Havilland Dash 8")))[0].must, ["philippineairlines", "dash8"])
    }

    func testGroundTransport() {
        let s = steps(TransportImages.forItem(tEvent("Transportation", "Tagbilaran Port → Cebu Pier 1, OceanJet", "Fast ferry")))
        XCTAssertEqual(s[0].query, "OceanJet ferry"); XCTAssertEqual(s[0].must, ["oceanjet"]); XCTAssertEqual(s.last?.query, "ferry boat")
        XCTAssertEqual(steps(TransportImages.forItem(tEvent("Ferry", "Port to island"))).map { $0.query }, ["ferry boat"])
        XCTAssertEqual(TransportImages.forItem(tEvent("Drive", "Drive to Fort Worth")), .myVehicle)
        XCTAssertEqual(TransportImages.forItem(tEvent("Transportation", "Airport", "Rental car")), .myVehicle)
        XCTAssertEqual(TransportImages.forItem(tEvent("Transportation", "Airport to hotel", "Grab/taxi")), .none)
        XCTAssertEqual(TransportImages.forItem(tEvent("Transportation", "Airport to hotel", "Van")), .none)
        XCTAssertEqual(TransportImages.forItem(tEvent("Dinner", "Dinner at Jollibee")), .none)
        XCTAssertEqual(TransportImages.forItem(tFlight("ZZ1", title: "x")), .none)
        XCTAssertEqual(steps(TransportImages.forItem(tEvent("Train", "Tokyo to Kyoto Shinkansen")))[0].query.capitalizedFirst, "Shinkansen")
        XCTAssertEqual(steps(TransportImages.forItem(tEvent("Bus", "Manila to Baguio")))[0].query, "intercity bus")
        XCTAssertEqual(steps(TransportImages.forItem(tEvent("Transportation", "To beach", "Tricycle")))[0].must, ["tricycle"])
        let p = TransportImages.vehiclePlan("2019 Toyota RAV4 XLE")!
        XCTAssertEqual(p.steps[0].query, "2019 Toyota RAV4 XLE"); XCTAssertEqual(p.steps[1].query, "toyota rav4")
        XCTAssertNil(TransportImages.vehiclePlan("   "))
        XCTAssertEqual(TransportImages.planeKey("Boeing 787-9"), "7879"); XCTAssertEqual(TransportImages.planeKey("Airbus A330-300"), "a330300")
        XCTAssertEqual(TransportImages.planeKey("De Havilland Dash 8"), "dash8")
        XCTAssertEqual(TransportImages.planeFamily("Boeing 787-9"), "787"); XCTAssertEqual(TransportImages.planeFamily("Airbus A330-300"), "a330")
    }

    let json = """
    {"query":{"pages":{
      "1":{"pageid":1,"title":"File:EVA Air Boeing 787-9 B-17887 economy interior May 2025.jpg","index":1,"imageinfo":[{"thumburl":"https://upload.wikimedia.org/t/1.jpg","width":4032,"height":3024,"mime":"image/jpeg","descriptionurl":"https://commons.wikimedia.org/wiki/File:a","extmetadata":{"Artist":{"value":"A"},"LicenseShortName":{"value":"CC BY 4.0"}}}]},
      "2":{"pageid":2,"title":"File:EVA Air Boeing 787-9 B-17887 at Munich May 2025.jpg","index":2,"imageinfo":[{"thumburl":"https://upload.wikimedia.org/t/2.jpg","width":8234,"height":5490,"mime":"image/jpeg","descriptionurl":"https://commons.wikimedia.org/wiki/File:b","extmetadata":{"Artist":{"value":"<a href=\\"//x\\">Jane Doe</a>"},"LicenseShortName":{"value":"CC BY 4.0"}}}]},
      "3":{"pageid":3,"title":"File:EVA Air 787-9 brochure.pdf","index":3,"imageinfo":[{"thumburl":"https://upload.wikimedia.org/t/3.jpg","width":2000,"height":2000,"mime":"application/pdf"}]},
      "4":{"pageid":4,"title":"File:EVA Air Boeing 787-9 tiny.jpg","index":4,"imageinfo":[{"thumburl":"https://upload.wikimedia.org/t/4.jpg","width":320,"height":200,"mime":"image/jpeg"}]},
      "5":{"pageid":5,"title":"File:EVA Air Boeing 787-9 B-17885 departing Taoyuan.jpg","index":5,"imageinfo":[{"thumburl":"http://insecure/5.jpg","width":4857,"height":2732,"mime":"image/jpeg"}]},
      "6":{"pageid":6,"title":"File:EVA Air Airbus A330 at Seattle.jpg","index":6,"imageinfo":[{"thumburl":"https://upload.wikimedia.org/t/6.jpg","width":3000,"height":2000,"mime":"image/jpeg"}]},
      "7":{"pageid":7,"title":"File:No imageinfo.jpg","index":7}
    }}}
    """

    func testCommonsResults() {
        let c = TransportImages.parseResults(json)
        XCTAssertEqual(c.map { $0.index }, [1, 2, 3, 4, 6])
        XCTAssertEqual(c[1].artist, "Jane Doe"); XCTAssertEqual(c[1].license, "CC BY 4.0")
        XCTAssertEqual(c[1].title, "EVA Air Boeing 787-9 B-17887 at Munich May 2025.jpg")
        XCTAssertEqual(TransportImages.credit(c[1]), "Jane Doe · CC BY 4.0 · Wikimedia Commons")
        XCTAssertEqual(TransportImages.pick(c, .init(query: "x", must: ["evaair", "7879"], label: "x"))?.index, 2)
        XCTAssertNil(TransportImages.pick(c, .init(query: "x", must: ["evaair", "787", "b17999"], label: "x")))
        XCTAssertEqual(TransportImages.pick(c, .init(query: "x", must: ["evaair", "a330"], label: "x"))?.index, 6)
        XCTAssertNotNil(TransportImages.pick(c, .init(query: "x", must: ["seattle"], label: "x")))
        XCTAssertTrue(TransportImages.parseResults("{\"batchcomplete\":\"\"}").isEmpty)
    }

    func testAirlines() {
        XCTAssertTrue(Airlines.forFlight("BR49").url.contains("evaair.com"))
        XCTAssertTrue(Airlines.forFlight("PR431").url.contains("philippineairlines.com"))
        XCTAssertTrue(Airlines.forFlight("DG6559").url.contains("cebupacificair.com"))
        XCTAssertTrue(Airlines.forFlight("XX12").url.hasPrefix("https://www.google.com/search?q=XX%20airline"))
        XCTAssertEqual(Airlines.code("5J521"), "5J"); XCTAssertNil(Airlines.code("Flight"))
        XCTAssertEqual(Airlines.allianceOf("BR49"), .STAR_ALLIANCE); XCTAssertNil(Airlines.allianceOf("PR431"))
        XCTAssertEqual(Airlines.seatMapsUrl("BR49", "Boeing 787-9"), "https://seatmaps.com/airlines/br-eva-air/boeing-787-9/")
        XCTAssertEqual(Airlines.seatMapsUrl("BR49", "?"), "https://seatmaps.com/airlines/br-eva-air/")
        XCTAssertEqual(Airlines.seatMapsUrl("XX1", "A320"), "https://seatmaps.com/")
        XCTAssertEqual(Airlines.firstReference("DQZUUS (Luis) / C2YF3G (Sabrina)"), "DQZUUS")
    }

    func testConfirmShotKeys() {
        XCTAssertEqual(SHA1.hex(Array("abc".utf8)), "a9993e364706816aba3e25717850c26c9cd0d89d")
        XCTAssertEqual(SHA1.hex([]), "da39a3ee5e6b4b0d3255bfef95601890afd80709")
        let k = ConfirmShots.key("HX-55 21", "t5_h1a2b_in")
        XCTAssertEqual(k, ConfirmShots.key("HX-55 21", "t5_h1a2b_out")); XCTAssertEqual(k, ConfirmShots.key("hx5521", "anything"))
        XCTAssertEqual(k.count, 20)
        XCTAssertEqual(ConfirmShots.key("", "t5_h9_in"), ConfirmShots.key("", "t5_h9_out"))
        XCTAssertNotEqual(ConfirmShots.key("", "t5_e1"), ConfirmShots.key("", "t5_e2"))
        XCTAssertNotEqual(ConfirmShots.key("12", "t5_e1"), ConfirmShots.key("12", "t5_e2"))
    }
}
