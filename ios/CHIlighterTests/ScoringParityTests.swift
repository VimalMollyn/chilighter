import XCTest
@testable import CHIlighter

/// The Swift scoring port against the website's own functions: ScoringParity.js
/// runs the settings script's code (taken out of apps/chi27.py as it is) on the
/// same index and inputs and writes ScoringParity.json; here the port runs on
/// the same inputs and must give the same answers, to the point.
final class ScoringParityTests: XCTestCase {
    private static var site: [String: Any] = [:]
    private static var ix: ScoringIndex!

    override class func setUp() {
        super.setUp()
        let bundle = Bundle(for: ScoringParityTests.self)
        let url = bundle.url(forResource: "ScoringParity", withExtension: "json")!
        site = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let dir = Bundle.main.resourceURL!.appendingPathComponent("Data")
        let raw = try! JSONDecoder().decode(RawIndex.self, from: Data(contentsOf: dir.appendingPathComponent("index.json")))
        ix = ScoringIndex(raw)
    }

    private var site: [String: Any] { Self.site }
    private var ix: ScoringIndex { Self.ix }

    private func keywords(_ any: Any?) -> [Keyword] {
        let data = try! JSONSerialization.data(withJSONObject: any ?? [])
        return try! JSONDecoder().decode([Keyword].self, from: data)
    }
    private func vector(_ any: Any?) -> PaperVector? {
        guard let list = any as? [[Any]] else { return nil }
        return PaperVector(terms: list.map { $0[0] as! String }, weights: list.map { ($0[1] as! NSNumber).doubleValue },
                           n: 1)
    }
    private func works(_ any: Any?) -> [(title: String, abstract: String, kws: [String])] {
        (any as! [[String: Any]]).map { ($0["title"] as! String, $0["abstract"] as! String, $0["kws"] as! [String]) }
    }

    private func assertSameProfile(_ mine: [(term: String, weight: Double)], _ theirs: Any?, _ what: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let theirs = theirs as! [[Any]]
        XCTAssertEqual(mine.count, theirs.count, "\(what): number of terms", file: file, line: line)
        for (a, b) in zip(mine, theirs) {
            XCTAssertEqual(a.term, b[0] as! String, "\(what): term order", file: file, line: line)
            XCTAssertEqual(a.weight, (b[1] as! NSNumber).doubleValue, "\(what): weight of \(a.term)", file: file, line: line)
        }
    }

    func testNormMatchesTheSiteAndPython() {
        let js = site["norm"] as! [String: String]
        let py = site["pyNorm"] as! [String: String]
        XCTAssertEqual(js.count, 37)
        for (s, expected) in js {
            XCTAssertEqual(Scoring.norm(s), expected, "norm(\(s.debugDescription)) against the site")
            XCTAssertEqual(Scoring.norm(s), py[s], "norm(\(s.debugDescription)) against _norm_text")
        }
        XCTAssertEqual(Scoring.stem("technologies"), "technology")
        XCTAssertEqual(Scoring.stem("ies"), "ies")
        XCTAssertEqual(Scoring.stem("glasses"), "glass")
        XCTAssertEqual(Scoring.stem("analysis"), "analysis")
        XCTAssertEqual(Scoring.plain("  Jürgen   O'Brien-Smith "), "jurgen o brien smith")
    }

    func testEveryScoreIsTheSame() {
        let cases = site["cases"] as! [[String: Any]]
        XCTAssertEqual(cases.count, 8)
        for c in cases {
            let name = c["name"] as! String
            let res = Scoring.computeScores(ix, keywords(c["keywords"]), vector(c["vec"]), c["muted"] as? [String],
                                            coloured: 10)
            let theirs = Dictionary(uniqueKeysWithValues: (c["scores"] as! [String: NSNumber]).map { (Int($0)!, $1.intValue) })
            XCTAssertEqual(res.scores.count, theirs.count, "\(name): papers scored")
            var differ = 0
            for (id, v) in theirs where res.scores[id] != v { differ += 1 }
            XCTAssertEqual(differ, 0, "\(name): scores that differ")
            XCTAssertEqual(res.counts, (c["counts"] as! [NSNumber]).map(\.intValue), "\(name): keyword counts")
            XCTAssertEqual(res.matched, (c["matched"] as! NSNumber).intValue, "\(name): highlighted")
            XCTAssertEqual(res.total, (c["total"] as! NSNumber).intValue, "\(name): total")
        }
    }

    func testPaperProfileAndKeywords() {
        let p = site["profile"] as! [String: Any]
        let w = works(p["works"])
        assertSameProfile(Scoring.paperProfile(ix, w.map { ($0.title, $0.abstract) }), p["vec"], "made-up papers")
        XCTAssertEqual(Scoring.generateKeywords(ix, w.map(\.kws)), p["generated"] as! [String])

        let few = site["few"] as! [String: Any]
        let fw = works(few["works"])
        assertSameProfile(Scoring.paperProfile(ix, fw.map { ($0.title, $0.abstract) }), few["vec"], "five papers")
        XCTAssertEqual(Scoring.generateKeywords(ix, fw.map(\.kws)), few["generated"] as! [String])
    }

    /// A real person's papers, read from the saved OpenAlex answer by the Swift
    /// client: the same works as the site's fetchWorks, then the same profile and keywords.
    func testRealPersonFromOpenAlex() async throws {
        let real = site["real"] as! [String: Any]
        let fetched = try await OpenAlexTests.fixtureClient().client.fetchWorks(real["key"] as! String)
        let mine = fetched.filter { !$0.title.isEmpty }
        let theirs = works(real["works"])
        XCTAssertEqual(mine.count, theirs.count)
        for (a, b) in zip(mine, theirs) {
            XCTAssertEqual(a.title, b.title)
            XCTAssertEqual(a.abstract, b.abstract)
            XCTAssertEqual(a.kws, b.kws)
        }
        assertSameProfile(Scoring.paperProfile(ix, mine.map { ($0.title, $0.abstract) }), real["vec"], "real person")
        XCTAssertEqual(Scoring.generateKeywords(ix, mine.map(\.kws)), real["generated"] as! [String])
    }

    func testRoundingAndSorting() {
        XCTAssertEqual(Scoring.jsRound(2.5), 3)
        XCTAssertEqual(Scoring.jsRound(-2.5), -2)
        XCTAssertEqual(Scoring.jsRound(0.49999999999999994), 0)
        XCTAssertEqual(Scoring.stableSorted([(1, "a"), (2, "b"), (1, "c"), (2, "d")]) { $0.0 > $1.0 }.map(\.1), ["b", "d", "a", "c"])
    }

    /// A full pass for someone with papers and ten keywords (the timing the
    /// report gives is from the app's Release build; this one is unoptimised).
    func testTimeOfAFullPass() {
        let c = (site["cases"] as! [[String: Any]]).first { ($0["name"] as! String) == "papers + ten keywords" }!
        let kw = keywords(c["keywords"]), vec = vector(c["vec"])
        measure { _ = Scoring.computeScores(ix, kw, vec, nil, coloured: 10) }
    }
}
