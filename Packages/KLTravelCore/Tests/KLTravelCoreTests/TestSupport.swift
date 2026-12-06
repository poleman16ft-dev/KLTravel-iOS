import Foundation
import XCTest
@testable import KLTravelCore

/// Test fixtures copied from the Android app's src/test/resources.
enum Res {
    static func text(_ name: String) -> String {
        let url = Bundle.module.url(forResource: "Resources/" + name, withExtension: nil)!
        return try! String(contentsOf: url, encoding: .utf8)
    }
    static func csv(_ name: String) -> [[String]] { Csv.parse(text(name)) }
}

func d(_ y: Int, _ m: Int, _ day: Int) -> LocalDate { LocalDate(y, m, day) }
func dt(_ y: Int, _ m: Int, _ day: Int, _ h: Int, _ mi: Int) -> LocalDateTime { LocalDateTime.of(y, m, day, h, mi) }

/// Port of planner/Fixtures.kt: "From/Subject/Date" header, blank line, body.
enum Fixtures {
    static func load(_ name: String) -> EmailMessage {
        let text = Res.text("fixtures/" + name)
        let head = text.substringBefore("\n\n"), body = text.substringAfter("\n\n")
        var h: [String: String] = [:]
        for l in head.components(separatedBy: "\n") { h[l.substringBefore(":").trimmed] = l.substringAfter(":").trimmed }
        return EmailMessage(id: name, from: h["From"]!, subject: h["Subject"]!, date: LocalDate.parse(h["Date"]!)!, body: body)
    }
}
