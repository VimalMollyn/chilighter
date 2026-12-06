import XCTest
@testable import CHIlighter

/// The Starred page's list and the CSV export, against rows worked out by
/// hand from the website's scripts (_JS_STARRED and the export in _JS_SETTINGS).
final class StarredTests: XCTestCase {
    private let program = Program.bundled!
    private var demoScores: [Int: Int] { program.loadDemo()!.scoresByID }

    /// The reference pictures' stars: papers 222218, 223512 and 221863, and session s285.
    private let briefStars: Set<String> = ["222218", "223512", "s285", "221863"]

    func testListing() {
        let list = StarredListing(program: program, starred: briefStars)
        // s285 lists papers, so it is not listed itself; its two starred papers are, by time
        XCTAssertEqual(list.groups.map(\.session.id), ["s182", "s285"])
        XCTAssertEqual(list.groups.map(\.own), [false, false])
        XCTAssertEqual(list.groups[1].papers.map(\.id), [222218, 223512])
        XCTAssertEqual(list.status, "3 papers")

        let more = StarredListing(program: program, starred: ["e251837", "214894", "225538"])
        XCTAssertEqual(more.groups.map(\.session.id), ["s0", "e251837", "s413"])
        XCTAssertEqual(more.groups.map(\.own), [false, true, false])
        XCTAssertEqual(more.status, "2 papers, 1 event")

        XCTAssertEqual(StarredListing(program: program, starred: []).status,
                       "Nothing starred yet. Open a paper or a session and tap its star.")
        // (an author starred as a whole, with none of their papers: nothing to list)
        XCTAssertEqual(StarredListing(program: program, starred: ["a214309"]).status,
                       "Nothing starred yet. Open a paper or a session and tap its star.")
    }

    func testCSVForTheBriefsStars() throws {
        let csv = try XCTUnwrap(StarredCSV.make(program: program, starred: briefStars, scores: demoScores))
        XCTAssertEqual(csv.rows, 3)
        let expected = "\u{FEFF}" + [
            "Title,Authors,Day,Date,Start,End,Session,Room,Type,Award,Score,DOI,PDF,Page",
            "AI That Moves With You: A Review of Interactive Technologies Powered by Large Foundation Models for Mobility Impairment,"
                + "\"Duosi Dai, Yuchong Zhang, Yong Ma, Danica Kragic\",Wed,2026-04-15,09:36,09:48,"
                + "Practical and Adaptive Accessibility,P1 - Room 132,Paper,Best Paper,5.5,10.1145/3772318.3791239,"
                + "https://dl.acm.org/doi/pdf/10.1145/3772318.3791239,https://chilighter.com/chi27/content/221863",
            "How They Type: Eye and Finger Movement Strategies in Typing of Individuals with Cerebral Palsy,"
                + "\"Tingting Song, Liangyue Han, Yunfei Bi, Jingting Li, Mingming Fan, Yan Wang, Ranran Hao, Su-Jing Wang, Xiaolan Fu\","
                + "Thu,2026-04-16,09:00,09:12,Assistive Tech and Professional Inclusion,P1 - Room 117,Paper,Best Paper,5.5,"
                + "10.1145/3772318.3791184,https://dl.acm.org/doi/pdf/10.1145/3772318.3791184,https://chilighter.com/chi27/content/222218",
            "\"\"\"My Brother Is a School Principal, Earns About $80,000 Per Year... But When the Kids See Me, 'Wow, Uncle, You Have "
                + "1,500 Followers on TikTok!'\"\": A Study of Blind TikTokers' Alternative Professional Development Experiences\","
                + "\"Yao Lyu, Tawanna R Dillahunt, Jiaying \"\"Lizzy\"\" Liu, John M. Carroll\",Thu,2026-04-16,09:24,09:36,"
                + "Assistive Tech and Professional Inclusion,P1 - Room 117,Paper,,,10.1145/3772318.3790567,"
                + "https://dl.acm.org/doi/pdf/10.1145/3772318.3790567,https://chilighter.com/chi27/content/223512",
        ].joined(separator: "\r\n") + "\r\n"
        XCTAssertEqual(csv.text, expected)
        // UTF-8 with the mark at the very start: EF BB BF
        XCTAssertEqual(Array(Data(csv.text.utf8).prefix(3)), [0xEF, 0xBB, 0xBF])
    }

    /// A session that lists nothing, a talk with no DOI, a poster with no time of its own.
    func testCSVEventsAndGaps() throws {
        let csv = try XCTUnwrap(StarredCSV.make(program: program, starred: ["e251837", "214894", "225538"], scores: [:]))
        XCTAssertEqual(csv.rows, 3)
        XCTAssertEqual(csv.text.components(separatedBy: "\r\n").dropFirst().dropLast(), [
            "Anticipatory Arts,Pep Gatell,Mon,2026-04-13,09:30,10:30,Opening Plenary & Keynote,Auditorium,Keynote,,,,,"
                + "https://chilighter.com/chi27/content/214894",
            "CHI2027 Lunch (invitation only),,Mon,2026-04-13,12:45,,CHI2027 Lunch (invitation only),VIP Room,Event,,,,,"
                + "https://chilighter.com/chi27/session/e251837",
            "Training for the Future: Preparing Humans for Effective Human-AI Programming,Qianou Ma,Wed,2026-04-15,16:30,,"
                + "Student Mentoring Program: Dissertation Research Roundtable,Banquet Hall,Mentoring,,,10.1145/3772363.3799213,"
                + "https://dl.acm.org/doi/pdf/10.1145/3772363.3799213,https://chilighter.com/chi27/content/225538",
        ])
    }

    func testCSVNothingStarred() throws {
        XCTAssertNil(StarredCSV.make(program: program, starred: [], scores: [:]))
        // something starred, but nothing it lists: the heading row alone
        let csv = try XCTUnwrap(StarredCSV.make(program: program, starred: ["a214309"], scores: [:]))
        XCTAssertEqual(csv.rows, 0)
        XCTAssertEqual(csv.text, "\u{FEFF}Title,Authors,Day,Date,Start,End,Session,Room,Type,Award,Score,DOI,PDF,Page\r\n")
    }

    func testCells() {
        XCTAssertEqual(StarredCSV.cell("plain"), "plain")
        XCTAssertEqual(StarredCSV.cell("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(StarredCSV.cell("+1"), "'+1")
        XCTAssertEqual(StarredCSV.cell("@home"), "'@home")
        XCTAssertEqual(StarredCSV.cell("-a, b"), "\"'-a, b\"")
        XCTAssertEqual(StarredCSV.cell("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(StarredCSV.cell("two\nlines"), "\"two\nlines\"")
        XCTAssertEqual(StarredCSV.cell("a\r\nb"), "\"a\r\nb\"")
        XCTAssertEqual(StarredCSV.cell(""), "")
    }
}
