import Foundation

/// Finding the person in OpenAlex (a public index of research papers), called
/// straight from the device as the website calls it from the browser: the same
/// requests with the same parameters, nothing else in them. Only the name or
/// ORCID iD typed goes out: no key, no contact address, no own User-Agent.
///
/// `get` fetches an address; tests give it saved answers instead of the network.
struct OpenAlex: Sendable {
    var get: @Sendable (URL) async throws -> Data

    struct HTTPError: Error { let status: Int }

    /// The network. (An ephemeral session: nothing is kept between launches.)
    static let live: OpenAlex = {
        let session = URLSession(configuration: .ephemeral)
        return OpenAlex { url in
            var request = URLRequest(url: url)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else { throw HTTPError(status: status) }
            return data
        }
    }()

    private func getJSON<T: Decodable>(_ url: String, as: T.Type) async throws -> T {
        guard let u = URL(string: url) else { throw URLError(.badURL) }
        return try JSONDecoder().decode(T.self, from: try await get(u))
    }

    static let base = "https://api.openalex.org"

    /// encodeURIComponent
    static func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: uriComponent) ?? ""
    }
    private static let uriComponent = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")

    // MARK: Answers, as decoded

    struct Institution: Decodable, Sendable {
        let id: String?
        let display_name: String?
    }
    struct Affiliation: Decodable, Sendable {
        let institution: Institution?
        let years: [Int]?
    }
    struct AuthorRecord: Decodable, Sendable {
        let id: String?
        let display_name: String?
        let hint: String?
        let works_count: Int?
        let cited_by_count: Int?
        let last_known_institutions: [Institution?]?
        let affiliations: [Affiliation]?
    }
    struct Results<T: Decodable & Sendable>: Decodable, Sendable {
        struct Meta: Decodable, Sendable { let count: Int? }
        let meta: Meta?
        let results: [T]?
    }
    struct WorkRecord: Decodable, Sendable {
        struct Keyword: Decodable, Sendable { let display_name: String? }
        struct Authorship: Decodable, Sendable {
            struct Author: Decodable, Sendable { let id: String? }
            let author: Author?
            let institutions: [Institution]?
        }
        let title: String?
        let abstract_inverted_index: [String: [Int]]?
        let keywords: [Keyword]?
        let authorships: [Authorship]?
    }

    /// Somebody in a result list.
    struct Person: Equatable, Sendable {
        /// "id:A123" or "orcid:0000-..."
        var key: String
        var name: String
        /// where they work, as listed after the name
        var aff: String = ""
        var cites: Int = 0
        /// "12 papers · 340 citations"
        var sub: String
        /// 1: found among people OpenAlex files under Human-Computer Interaction
        var hci: Int = 0
    }

    /// A paper of theirs, as the scoring takes it.
    struct Work: Equatable, Sendable {
        var title: String
        var abstract: String
        var kws: [String]
    }

    // MARK: The searches

    static func papersLabel(_ n: Int) -> String { "\(n)" + (n == 1 ? " paper" : " papers") }
    private static func lastPart(_ id: String?) -> String { String((id ?? "").split(separator: "/", omittingEmptySubsequences: false).last ?? "") }

    /// Results appear as you type, from OpenAlex's author autocomplete (free, no
    /// key, matches half-typed names, and knows most people's institution).
    /// Namesakes come back in no useful order, so the most cited go first.
    func searchPeople(_ q: String) async throws -> [Person] {
        let d = try await getJSON(Self.base + "/autocomplete/authors?q=" + Self.encode(q), as: Results<AuthorRecord>.self)
        let people = (d.results ?? []).filter { ($0.works_count ?? 0) > 0 }
        return Scoring.stableSorted(people) { ($0.cited_by_count ?? 0) > ($1.cited_by_count ?? 0) }.map { r in
            Person(key: "id:" + Self.lastPart(r.id), name: r.display_name ?? "", aff: r.hint ?? "",
                   cites: r.cited_by_count ?? 0,
                   sub: Self.papersLabel(r.works_count ?? 0) + " · \(r.cited_by_count ?? 0) citations")
        }
    }

    static let hciFilter = "topics.subfield.id:1709"
    static let placeLooks = 3
    static let maxPlaces = 4

    /// The full author search, whole-word matches best first: first among people
    /// filed under HCI (`hci`), or among everyone. Not free (keyless: about 100 a
    /// day per network address), so the page asks it once per name (see
    /// SettingsModel). Whoever is at several places at once has their newest
    /// papers looked at to say which comes first.
    func searchDeep(_ q: String, hci: Bool) async throws -> [Person] {
        let url = Self.base + "/authors?per-page=25" + (hci ? "&filter=" + Self.hciFilter : "") +
            "&select=id,display_name,works_count,cited_by_count,last_known_institutions,affiliations&search=" + Self.encode(q)
        let d = try await getJSON(url, as: Results<AuthorRecord>.self)
        let records = (d.results ?? []).filter { ($0.works_count ?? 0) > 0 }
        let people = records.map { r in
            Person(key: "id:" + Self.lastPart(r.id), name: r.display_name ?? "", cites: r.cited_by_count ?? 0,
                   sub: Self.papersLabel(r.works_count ?? 0) + " · \(r.cited_by_count ?? 0) citations")
        }
        // (the first few as they will be listed who are at more than one place)
        let byKey = Dictionary(zip(people.map(\.key), records), uniquingKeysWith: { a, _ in a })
        let unsure = Self.closest(q, people)
            .filter { (byKey[$0.key]?.last_known_institutions ?? []).count > 1 }
            .prefix(Self.placeLooks)
            .map(\.key)
        var places: [String: [String: Double]] = [:]
        await withTaskGroup(of: (String, [String: Double]?).self) { group in
            for key in unsure {
                group.addTask { (key, await self.recentPlaces(String(key.dropFirst(3)))) }
            }
            for await (key, n) in group { if let n { places[key] = n } }
        }
        return zip(people, records).map { a, r in
            var p = a
            p.hci = hci ? 1 : 0
            p.aff = Self.instNames(r.last_known_institutions, r.affiliations, places[a.key])
            return p
        }
    }

    /// How much of a person's newest work comes from each institution: their 25
    /// newest papers, each counting four fifths of the one before it. nil if the
    /// call fails.
    func recentPlaces(_ id: String) async -> [String: Double]? {
        let url = Self.base + "/works?per-page=25&sort=publication_date:desc&select=authorships&filter=author.id:" + id
        guard let d = try? await getJSON(url, as: Results<WorkRecord>.self) else { return nil }
        var n: [String: Double] = [:]
        for (at, w) in (d.results ?? []).enumerated() {
            for a in w.authorships ?? [] where Self.lastPart(a.author?.id) == id {
                for i in a.institutions ?? [] {
                    let k = i.id ?? "null"
                    n[k] = (n[k] ?? 0) + pow(0.8, Double(at))
                }
            }
        }
        return n
    }

    /// Everywhere a person is last known to work, where they are now first:
    /// most of their newest work first (`papers`), then the latest year they
    /// published from a place, then the one joined later.
    static func instNames(_ list: [Institution?]?, _ history: [Affiliation]?, _ papers: [String: Double]? = nil) -> String {
        var years: [String: (Int, Int)] = [:]
        for h in history ?? [] {
            if let inst = h.institution, let y = h.years, !y.isEmpty { years[inst.id ?? "null"] = (y.max()!, y.min()!) }
        }
        struct Found { let name: String; let n: Double; let y: (Int, Int); let at: Int }
        var found: [Found] = []
        for i in list ?? [] {
            guard let i, let name = i.display_name, !name.isEmpty, !found.contains(where: { $0.name == name }) else { continue }
            let id = i.id ?? "null"
            found.append(Found(name: name, n: papers?[id] ?? 0, y: years[id] ?? (0, 0), at: found.count))
        }
        let names = Scoring.stableSorted(found) { a, b in
            if a.n != b.n { return a.n > b.n }
            if a.y.0 != b.y.0 { return a.y.0 > b.y.0 }
            if a.y.1 != b.y.1 { return a.y.1 > b.y.1 }
            return a.at < b.at
        }.map(\.name)
        return names.prefix(maxPlaces).joined(separator: "; ") +
            (names.count > maxPlaces ? "; +\(names.count - maxPlaces) more" : "")
    }

    /// Every typed word must start one of the name's words.
    static func fits(_ words: [String], _ parts: [String]) -> Bool {
        words.allSatisfy { w in parts.contains { $0.hasPrefix(w) } }
    }

    /// Keep only people whose name really contains what was typed (if that
    /// leaves nobody, keep them all), then: a name with a typed word in full
    /// before one that only starts with it, a one-word record last, and within
    /// each the people filed under HCI first, then the most cited.
    static func closest(_ q: String, _ found: [Person]) -> [Person] {
        let words = Scoring.plain(q).split(separator: " ").map(String.init)
        struct Rated { let a: Person; let ok: Bool; let whole: Int; let bare: Int }
        let rated = found.map { a -> Rated in
            let parts = Scoring.plain(a.name).split(separator: " ").map(String.init)
            return Rated(a: a, ok: fits(words, parts), whole: words.filter { parts.contains($0) }.count,
                         bare: parts.count < 2 ? 1 : 0)
        }
        let strict = rated.filter(\.ok)
        return Scoring.stableSorted(strict.isEmpty ? rated : strict) { x, y in
            if x.bare != y.bare { return x.bare < y.bare }
            if x.whole != y.whole { return x.whole > y.whole }
            if x.a.hci != y.a.hci { return x.a.hci > y.a.hci }
            return x.a.cites > y.a.cites
        }.map(\.a)
    }

    /// The names on show plus what a fuller search found. (The fuller one knows
    /// every place someone works, so its list replaces the quick one's for anyone with several.)
    static func merged(_ found: [Person], _ more: [Person]) -> [Person] {
        let have = Set(found.map(\.key))
        let fuller = Dictionary(more.map { ($0.key, $0) }, uniquingKeysWith: { _, b in b })
        return found.map { a in
            guard let m = fuller[a.key] else { return a }
            var p = a
            p.hci = a.hci != 0 ? a.hci : m.hci
            if let r = m.aff.range(of: "; "), r.lowerBound > m.aff.startIndex { p.aff = m.aff }
            return p
        } + more.filter { !have.contains($0.key) }
    }

    // MARK: ORCID and papers

    /// An ORCID iD anywhere in the text (also inside an orcid.org link), in capitals.
    static func orcid(in text: String) -> String? {
        guard let m = orcidRE.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return text[r].uppercased()
    }
    private static let orcidRE = try! NSRegularExpression(pattern: "([0-9]{4}-[0-9]{4}-[0-9]{4}-[0-9]{3}[0-9Xx])")

    /// Who an ORCID iD is: their name, and where they work with the iD after it.
    /// Unknown, or the lookup failed: just the iD (their papers are still tried).
    func orcidPerson(_ id: String) async -> (name: String, sub: String) {
        let url = Self.base + "/authors/orcid:" + id + "?select=display_name,works_count,last_known_institutions,affiliations"
        guard let a = try? await getJSON(url, as: AuthorRecord.self) else { return ("ORCID " + id, "") }
        let aff = Self.instNames(a.last_known_institutions, a.affiliations)
        let name = a.display_name.flatMap { $0.isEmpty ? nil : $0 } ?? "ORCID " + id
        return (name, [aff, "ORCID " + id].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    /// Their papers (titles, abstracts, OpenAlex's keywords), newest first.
    /// Someone with more than 100 papers is read from their 30 most recent only,
    /// so old topics do not swamp what they do now.
    func fetchWorks(_ key: String) async throws -> [Work] {
        let filter = key.hasPrefix("orcid:") ? "author.orcid:" + key.dropFirst(6) : "author.id:" + key.dropFirst(3)
        let url = Self.base + "/works?per-page=100&sort=publication_date:desc&select=title,abstract_inverted_index,keywords&filter=" + filter
        let d = try await getJSON(url, as: Results<WorkRecord>.self)
        let many = (d.meta?.count ?? 0) > 100
        return (d.results ?? []).prefix(many ? 30 : 100).map { w in
            Work(title: w.title ?? "", abstract: Self.abstract(w.abstract_inverted_index ?? [:]),
                 kws: (w.keywords ?? []).map { $0.display_name ?? "" })
        }
    }

    /// An abstract from OpenAlex's word -> positions list (a position nothing
    /// is at stays empty, as in the site's array join).
    static func abstract(_ inv: [String: [Int]]) -> String {
        guard let last = inv.values.lazy.flatMap({ $0 }).max(), last >= 0 else { return "" }
        var words = [String](repeating: "", count: last + 1)
        for (word, positions) in inv { for p in positions where p >= 0 { words[p] = word } }
        return words.joined(separator: " ")
    }
}
