import XCTest
@testable import CHIlighter

/// Search against answers worked out from the website's own script
/// (_JS_SEARCH run on its search.json, with the example scores and the
/// reference pictures' stars).
final class SearchTests: XCTestCase {
    private static var corpus: (SearchCore, SearchPeople, [Int: Int])?

    private func setUpCorpus() async throws -> (SearchCore, SearchPeople, [Int: Int]) {
        if let c = Self.corpus { return c }
        let program = try XCTUnwrap(Program.bundled)
        let loaded = await program.loadedDetails()
        let details = try XCTUnwrap(loaded)
        let c = (SearchCore(sessions: program.sessions, items: program.items), SearchPeople(details),
                 try XCTUnwrap(program.loadDemo()).scoresByID)
        Self.corpus = c
        return c
    }

    private func search(_ q: String) async throws -> SearchResults {
        let (core, people, scores) = try await setUpCorpus()
        return SearchEngine.run(q, core: core, people: people, scores: scores)
    }

    private func ids(_ g: SearchGroup) -> [String] { g.rows.map(\.id) }

    func testFold() {
        XCTAssertEqual(SearchFold.fold("Jürgen GARCÍA"), "jurgen garcia")
        XCTAssertEqual(SearchEngine.words("  Two   Words "), ["two", "words"])
    }

    func testTooShortSaysNothing() async throws {
        let r = try await search("a")
        XCTAssertEqual(r.status, "")
        XCTAssertTrue(r.groups.isEmpty)
        let blank = try await search("   ")
        XCTAssertEqual(blank.status, "")
    }

    func testNothingFound() async throws {
        let none = try await search("zzzzqx")
        XCTAssertEqual(none.status, "Nothing found for “zzzzqx”.")
        // (the query as typed, trimmed at the ends only)
        let two = try await search("  two   words ")
        XCTAssertEqual(two.status, "Nothing found for “two   words”.")
    }

    func testPersonAndAward() async throws {
        let r = try await search("hudson")
        XCTAssertEqual(r.status, "1 paper, 1 author, 0 affiliations, 0 sessions")
        XCTAssertEqual(r.groups.map(\.heading), ["Authors", "Papers"])
        XCTAssertEqual(r.groups[0].rows[0].route, .author(216519))
        XCTAssertEqual(r.groups[0].rows[0].place, "Carnegie Mellon University · 1 paper")
        XCTAssertEqual(r.groups[1].rows[0].route, .item(222670))
        XCTAssertEqual(r.groups[1].rows[0].award, .best)
    }

    /// A name with a word starting with what was typed first, then the most papers.
    func testPeopleRanking() async throws {
        let r = try await search("ogan")
        XCTAssertEqual(r.status, "14 papers, 9 authors, 1 affiliation, 0 sessions")
        XCTAssertEqual(r.groups.map(\.heading), ["Affiliations", "Authors (first 8)", "Papers"])
        XCTAssertEqual(Array(ids(r.groups[1]).prefix(4)), ["a220793", "a227736", "a214434", "a214505"])
        XCTAssertEqual(r.groups[1].rows.count, 8)
        // accents folded both ways: "garcia" finds "Pérez-García"
        let g = try await search("garcia")
        XCTAssertEqual(Array(ids(g.groups[0]).prefix(4)), ["a215535", "a219651", "a225457", "a217281"])
    }

    func testAffiliationsByPapers() async throws {
        let r = try await search("carnegie")
        XCTAssertEqual(r.status, "0 papers, 0 authors, 5 affiliations, 0 sessions")
        XCTAssertEqual(r.groups[0].heading, "Affiliations")
        XCTAssertEqual(r.groups[0].rows[0].route, .affiliation("Carnegie Mellon University"))
        XCTAssertEqual(r.groups[0].rows[0].place, "103 papers · 173 people")
        XCTAssertEqual(r.groups[0].rows[1].place, "2 papers · 1 person")
    }

    /// Title matches before author matches, the best score first in each; 40 at most.
    func testPapersRanking() async throws {
        let r = try await search("haptic")
        XCTAssertEqual(r.status, "42 papers, 0 authors, 0 affiliations, 7 sessions")
        XCTAssertEqual(r.groups.map(\.heading), ["Sessions", "Papers (first 40)"])
        XCTAssertEqual(Array(ids(r.groups[0]).prefix(4)), ["s216", "s258", "s332", "s243"])
        XCTAssertEqual(r.groups[0].rows[0].place, "Mon 11:15 · Paper · P1 - Room 118")
        XCTAssertEqual(Array(ids(r.groups[1]).prefix(4)), ["221849", "222083", "222198", "222202"])
        XCTAssertEqual(r.groups[1].rows.count, 40)
        XCTAssertEqual(r.groups[1].rows[0].place, "Fri 11:15 · Novel Mobile and Tangible Interactions")
    }

    /// Award winners answer to their award's name, plurals included, and are listed in full.
    func testAwardWinners() async throws {
        let best = try await search("best papers")
        XCTAssertEqual(best.status, "62 papers, 0 authors, 0 affiliations, 0 sessions")
        XCTAssertEqual(best.groups.map(\.heading), ["Best Papers"])
        XCTAssertEqual(best.groups[0].rows.count, 62)
        XCTAssertEqual(Array(ids(best.groups[0]).prefix(3)), ["222083", "223079", "222036"])

        let both = try await search("awards")
        XCTAssertEqual(both.groups.map(\.heading), ["Sessions", "Papers", "Award winners"])
        XCTAssertEqual(both.groups[2].rows.count, 275)

        let mixed = try await search("award vr")
        XCTAssertEqual(mixed.groups.map(\.heading), ["Award winners"])
        XCTAssertEqual(Array(ids(mixed.groups[0]).prefix(3)), ["222083", "222512", "222891"])
        let bestHaptic = try await search("best haptic")
        XCTAssertEqual(bestHaptic.groups.first.map(ids), ["222083", "222036"])
    }

    func testMarks() {
        let t = SearchEngine.marked("Haptic and Multisensory Haptics", [Array("haptic".utf16)])
        let marked = t.runs.filter { $0.backgroundColor != nil }.map { String(t[$0.range].characters) }
        XCTAssertEqual(marked, ["Haptic", "Haptic"])
        let j = SearchEngine.marked("Jürgen Steimle", [Array("jurgen".utf16)])
        XCTAssertEqual(j.runs.filter { $0.backgroundColor != nil }.map { String(j[$0.range].characters) }, ["Jürgen"])
    }

    /// Without the details (still loading), papers and sessions are searched already.
    func testWithoutPeople() async throws {
        let (core, _, scores) = try await setUpCorpus()
        let r = SearchEngine.run("hudson", core: core, people: nil, scores: scores)
        XCTAssertEqual(r.status, "1 paper, 0 authors, 0 affiliations, 0 sessions")
    }

    // MARK: Timing (Debug build on the simulator; see the report for the numbers)

    func testTimeTwoLetters() async throws { try await time("ha") }
    func testTimeCommonWord() async throws { try await time("the") }
    func testTimeSeveralWords() async throws { try await time("virtual reality haptic feedback") }

    private func time(_ q: String) async throws {
        let (core, people, scores) = try await setUpCorpus()
        var ms: [Double] = []
        for _ in 0..<30 {
            let t = CFAbsoluteTimeGetCurrent()
            _ = SearchEngine.run(q, core: core, people: people, scores: scores)
            ms.append((CFAbsoluteTimeGetCurrent() - t) * 1000)
        }
        ms.sort()
        print("search timing \"\(q)\": median \(String(format: "%.2f", ms[15])) ms, worst \(String(format: "%.2f", ms[29])) ms")
        measure { _ = SearchEngine.run(q, core: core, people: people, scores: scores) }
    }

    func testTimeBuildingCorpus() throws {
        let program = try XCTUnwrap(Program.bundled)
        let t = CFAbsoluteTimeGetCurrent()
        _ = SearchCore(sessions: program.sessions, items: program.items)
        print("search timing corpus (sessions, papers): \(String(format: "%.1f", (CFAbsoluteTimeGetCurrent() - t) * 1000)) ms")
    }
}
