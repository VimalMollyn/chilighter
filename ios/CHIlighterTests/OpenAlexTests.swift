import XCTest
@testable import CHIlighter

/// The OpenAlex client without the network: OpenAlexFixtures.json holds the
/// answers OpenAlex gave to the site's own requests (recorded by
/// ScoringParity.js --record), and ScoringParity.json what the site's code made
/// of them. The Swift client must ask the same addresses and list the same people.
final class OpenAlexTests: XCTestCase {
    /// Records the addresses asked.
    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [String] = []
        func add(_ s: String) { lock.lock(); list.append(s); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return list }
    }

    static func fixtureClient() -> (client: OpenAlex, asked: Asked) {
        let url = Bundle(for: OpenAlexTests.self).url(forResource: "OpenAlexFixtures", withExtension: "json")!
        let saved = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let asked = Asked()
        let client = OpenAlex { u in
            asked.add(u.absoluteString)
            guard let body = saved[u.absoluteString] else { throw OpenAlex.HTTPError(status: 404) }
            if let failed = body as? [String: Any], let status = failed["__status"] as? Int {
                throw OpenAlex.HTTPError(status: status)
            }
            return try JSONSerialization.data(withJSONObject: body)
        }
        return (client, asked)
    }

    private static let site: [String: Any] = {
        let url = Bundle(for: OpenAlexTests.self).url(forResource: "ScoringParity", withExtension: "json")!
        return try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }()

    private func assertSame(_ mine: [OpenAlex.Person], _ theirs: Any?, _ what: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        let theirs = theirs as! [[String: Any]]
        XCTAssertEqual(mine.count, theirs.count, "\(what): how many", file: file, line: line)
        for (a, b) in zip(mine, theirs) {
            XCTAssertEqual(a.key, b["key"] as? String, what, file: file, line: line)
            XCTAssertEqual(a.name, b["name"] as? String, what, file: file, line: line)
            XCTAssertEqual(a.aff, (b["aff"] as? String) ?? "", "\(what): \(a.name)", file: file, line: line)
            XCTAssertEqual(a.sub, b["sub"] as? String, what, file: file, line: line)
            XCTAssertEqual(a.cites, (b["cites"] as? NSNumber)?.intValue ?? 0, what, file: file, line: line)
            XCTAssertEqual(a.hci, (b["hci"] as? NSNumber)?.intValue ?? 0, what, file: file, line: line)
        }
    }

    /// The quick search, the one among HCI people, the one among everyone, merged
    /// and ordered as the page does it, for each saved name.
    func testSearchesListTheSamePeople() async throws {
        let (client, asked) = Self.fixtureClient()
        let searches = Self.site["search"] as! [String: [String: Any]]
        XCTAssertFalse(searches.isEmpty)
        for (q, s) in searches {
            let quick = try await client.searchPeople(q)
            assertSame(OpenAlex.closest(q, quick), s["quick"], "\(q): quick")
            let words = Scoring.plain(q).split(separator: " ").map(String.init)
            let hci = (try? await client.searchDeep(q, hci: true)) ?? []
            var all = OpenAlex.merged(quick, hci)
            let hciHas = hci.contains { OpenAlex.fits(words, Scoring.plain($0.name).split(separator: " ").map(String.init)) }
            XCTAssertEqual(hciHas, s["hciHas"] as? Bool, q)
            if hciHas { assertSame(OpenAlex.closest(q, all), s["afterHci"], "\(q): after the HCI search") }
            if let more = try? await client.searchDeep(q, hci: false) { all = OpenAlex.merged(all, more) }
            assertSame(OpenAlex.closest(q, all), s["final"], "\(q): everyone")
        }
        let orcid = await client.orcidPerson("0000-0002-8298-1097")
        let theirs = Self.site["orcid"] as! [String: String]
        XCTAssertEqual(orcid.name, theirs["name"])
        XCTAssertEqual(orcid.sub, theirs["sub"])
        let works = try await client.fetchWorks("orcid:0000-0002-8298-1097")
        XCTAssertEqual(works.count, (Self.site["orcidWorks"] as! NSNumber).intValue)
        // nothing asked that the site did not ask
        XCTAssertEqual(Set(asked.all).subtracting(Self.site["asked"] as! [String]), [])
    }

    func testDecoding() throws {
        // an abstract with a hole in it and words out of order
        XCTAssertEqual(OpenAlex.abstract(["world": [1], "Hello": [0], "again": [3]]), "Hello world  again")
        XCTAssertEqual(OpenAlex.abstract([:]), "")
        let json = """
        {"meta":{"count":150},"results":[{"title":null,"abstract_inverted_index":null,"keywords":[{"display_name":"HCI"},{}]}]}
        """
        let client = OpenAlex { _ in Data(json.utf8) }
        let expectation = expectation(description: "works")
        Task {
            let works = try await client.fetchWorks("id:A1")
            XCTAssertEqual(works, [OpenAlex.Work(title: "", abstract: "", kws: ["HCI", ""])])
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 5)
    }

    func testOrcidAndEncoding() {
        XCTAssertEqual(OpenAlex.orcid(in: "https://orcid.org/0000-0002-1825-009x"), "0000-0002-1825-009X")
        XCTAssertNil(OpenAlex.orcid(in: "0000-0002-1825"))
        XCTAssertEqual(OpenAlex.encode("ben shneiderman"), "ben%20shneiderman")
        XCTAssertEqual(OpenAlex.encode("Müller & co/x?(1)"), "M%C3%BCller%20%26%20co%2Fx%3F(1)")
        XCTAssertEqual(OpenAlex.instNames([.init(id: "a", display_name: "A"), .init(id: "b", display_name: "B")],
                                          [.init(institution: .init(id: "b", display_name: "B"), years: [2024, 2020])]),
                       "B; A")
        XCTAssertEqual(OpenAlex.instNames([.init(id: "a", display_name: "A"), .init(id: "b", display_name: "B")],
                                          nil, ["a": 1.8, "b": 0.8]), "A; B")
    }
}
