import XCTest
@testable import CHIlighter

/// The Calendar button's event against what the website gives for the same
/// papers (/chi27/ical/<id> and the data-links attribute of /chi27/content/<id>,
/// taken from the running site).
final class PaperCalendarTests: XCTestCase {
    private func event(_ id: Int) throws -> CalendarEvent {
        let program = try XCTUnwrap(Program.bundled)
        let item = try XCTUnwrap(program.item(id))
        let session = try XCTUnwrap(program.session(of: item))
        return CalendarEvent(item: item, session: session, timeZone: program.timeZone)
    }

    /// 2026-12-06 06:28:59 UTC: the DTSTAMP of the website's file below.
    private let stamp = Date(timeIntervalSince1970: 1_796_538_539)

    func testICSMatchesWebsite() throws {
        let expected = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//CHI 2027 Program//EN",
            "METHOD:PUBLISH",
            "BEGIN:VEVENT",
            "UID:chi27-222218@chi27",
            "DTSTAMP:20261206T062859Z",
            "DTSTART:20260416T070000Z",
            "DTEND:20260416T071200Z",
            "SUMMARY:How They Type: Eye and Finger Movement Strategies in Typing of Individuals with Cerebral Palsy",
            "LOCATION:P1 - Room 117",
            "DESCRIPTION:Tingting Song\\, Liangyue Han\\, Yunfei Bi\\, Jingting Li\\, Mingming Fan\\, Yan Wang\\, Ranran Hao\\, Su-Jing Wang\\, Xiaolan Fu\\nSession: Assistive Tech and Professional Inclusion\\nhttps://doi.org/10.1145/3772318.3791184",
            "END:VEVENT",
            "END:VCALENDAR",
        ].joined(separator: "\r\n") + "\r\n"
        XCTAssertEqual(try event(222218).ics(stamp: stamp), expected)
        XCTAssertEqual(try event(222218).fileName, "chi27-222218.ics")
    }

    func testICSEdgeCases() throws {
        // a poster: no time of its own, so the session's
        var lines = try event(230124).ics(stamp: stamp).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[7], "DTSTART:20260413T121500Z")
        XCTAssertEqual(lines[8], "DTEND:20260413T134500Z")
        XCTAssertEqual(lines[10], "LOCATION:Area 1 + 2 + 3: posters")
        // no length at all: half an hour
        lines = try event(221837).ics(stamp: stamp).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[7], "DTSTART:20260413T091500Z")
        XCTAssertEqual(lines[8], "DTEND:20260413T094500Z")
        // commas in the title are escaped
        lines = try event(214806).ics(stamp: stamp).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[9], "SUMMARY:CHI Stitch ’n B*tch\\, A Feminist HCI Meetup")
        // no DOI: no line for it in the notes
        lines = try event(214894).ics(stamp: stamp).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[11], "DESCRIPTION:Pep Gatell\\nSession: Opening Plenary & Keynote")
    }

    func testLinksMatchWebsite() throws {
        let e = try event(222218)
        let title = "How%20They%20Type%3A%20Eye%20and%20Finger%20Movement%20Strategies%20in%20Typing%20of%20Individuals%20with%20Cerebral%20Palsy"
        let authors = "Tingting%20Song%2C%20Liangyue%20Han%2C%20Yunfei%20Bi%2C%20Jingting%20Li%2C%20Mingming%20Fan%2C%20Yan%20Wang%2C%20Ranran%20Hao%2C%20Su-Jing%20Wang%2C%20Xiaolan%20Fu"
        let session = "Session%3A%20Assistive%20Tech%20and%20Professional%20Inclusion"
        let doi = "https%3A%2F%2Fdoi.org%2F10.1145%2F3772318.3791184"
        let office = "path=%2Fcalendar%2Faction%2Fcompose&rru=addevent&startdt=2026-04-16T07%3A00%3A00Z&enddt=2026-04-16T07%3A12%3A00Z&subject=\(title)&location=P1%20-%20Room%20117&body=\(authors)%3Cbr%3E\(session)%3Cbr%3E\(doi)"
        XCTAssertEqual(e.link("google")?.absoluteString,
                       "https://calendar.google.com/calendar/r/eventedit?dates=20260416T090000%2F20260416T091200&ctz=Europe%2FMadrid&text=\(title)&location=P1%20-%20Room%20117&details=\(authors)%3Cbr%3E\(session)%3Cbr%3E\(doi)")
        XCTAssertEqual(e.link("ms365")?.absoluteString, "https://outlook.office.com/calendar/0/deeplink/compose?" + office)
        XCTAssertEqual(e.link("outlookcom")?.absoluteString, "https://outlook.live.com/calendar/0/deeplink/compose?" + office)
        XCTAssertEqual(e.link("yahoo")?.absoluteString,
                       "https://calendar.yahoo.com/?v=60&st=20260416T070000Z&et=20260416T071200Z&title=\(title)&in_loc=P1%20-%20Room%20117&desc=\(authors)%20\(session)%20\(doi)")
        XCTAssertNil(e.link("apple"))
        XCTAssertNil(e.link("ical"))
    }

    func testLinksEncodeLikePython() throws {
        // curly quotes, "+", "(", ")" and a half-hour event
        let e = try event(221837)
        XCTAssertEqual(e.link("google")?.absoluteString,
                       "https://calendar.google.com/calendar/r/eventedit?dates=20260413T111500%2F20260413T114500&ctz=Europe%2FMadrid&text=%E2%80%98I%20Will%20Dream%20Sweet%20Dreams%E2%80%99%3A%20Understanding%20Remote%20Companionship%20Volunteer%20Activities%20for%20Factual%20Orphans%20in%20Rural%20China&location=Area%201%20%2B%202%20%2B%203%3A%20videos&details=Jingjing%20Zhang%2C%20Yuanrong%20Tang%2C%20Yueqing%20Hu%2C%20Tianhong%20Wang%2C%20Hanchao%20Song%2C%20Zhicong%20Lu%2C%20Jiangtao%20Gong%3Cbr%3ESession%3A%20Video%20Presentations%20%28Papers%29%3Cbr%3Ehttps%3A%2F%2Fdoi.org%2F10.1145%2F3772318.3790937")
        // "*" and "'"
        let f = try event(214806)
        XCTAssertEqual(f.link("yahoo")?.absoluteString,
                       "https://calendar.yahoo.com/?v=60&st=20260416T121500Z&et=20260416T134500Z&title=CHI%20Stitch%20%E2%80%99n%20B%2Atch%2C%20A%20Feminist%20HCI%20Meetup&in_loc=P1%20-%20Room%20132&desc=Nadia%20Campo%20Woytuk%2C%20Nimra%20Ahmed%2C%20Mafalda%20Gamboa%2C%20Fiona%20Bell%2C%20Benedetta%20Lusi%2C%20Daisy%20O%27Neill%2C%20Michael%20Muller%2C%20Xinglin%20Sun%2C%20Amelia%20Lee%20Dogan%2C%20Adrian%20Petterson%2C%20Ana%20O%20Henriques%2C%20Gisela%20Reyes-Cruz%2C%20Anupriya%20Tuli%2C%20Angelika%20Strohmayer%20Session%3A%20CHI%20Stitch%20%E2%80%99n%20B%2Atch%2C%20A%20Feminist%20HCI%20Meetup%20https%3A%2F%2Fdoi.org%2F10.1145%2F3772363.3778787")
    }

    func testAppleEventNotes() throws {
        let e = try event(222218)
        XCTAssertEqual(e.title, "How They Type: Eye and Finger Movement Strategies in Typing of Individuals with Cerebral Palsy")
        XCTAssertEqual(e.location, "P1 - Room 117")
        XCTAssertEqual(e.end.timeIntervalSince(e.start), 12 * 60)
        XCTAssertEqual(e.notesText, "Tingting Song, Liangyue Han, Yunfei Bi, Jingting Li, Mingming Fan, Yan Wang, Ranran Hao, Su-Jing Wang, Xiaolan Fu\nSession: Assistive Tech and Professional Inclusion\nhttps://doi.org/10.1145/3772318.3791184")
    }
}
