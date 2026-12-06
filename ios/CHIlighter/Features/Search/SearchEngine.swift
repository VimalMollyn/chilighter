import SwiftUI

// The website's search (`run` in _JS_SEARCH), step for step: how the query is
// split and folded, what matches in each kind of thing, the order of the
// groups and of the results in them, how many are shown and what the status
// line says.

/// One result row (the website's `row`).
struct SearchRow: Identifiable, Sendable {
    let id: String
    let route: Route
    /// What it is starred under, if a star can show before its title (the last
    /// part of the website's link: a paper's id, a session's id, a person's id).
    let starKey: String?
    let title: AttributedString
    let sub: AttributedString?
    let place: String
    /// A paper's score, for its dot; nil for anything that is not a paper.
    let dot: Int?
    let award: Award?
}

struct SearchGroup: Identifiable, Sendable {
    let heading: String
    let rows: [SearchRow]
    var id: String { heading }
}

struct SearchResults: Sendable {
    /// The text in the box these answer, exactly as typed.
    let query: String
    let status: String
    let groups: [SearchGroup]

    static func empty(_ query: String) -> SearchResults { SearchResults(query: query, status: "", groups: []) }
}

enum SearchEngine {
    /// How many papers are listed.
    static let max = 40

    private struct AwardWords {
        let award: Award
        let many: String
        /// what each award answers to, in the singular
        let words: String
    }
    private static let awardWords: [Award: AwardWords] = [
        .best: AwardWords(award: .best, many: "Best Papers", words: "best paper award winner"),
        .hm: AwardWords(award: .hm, many: "Honorable Mentions", words: "honorable honourable mention award winner"),
    ]

    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    /// The query's words, folded: split at spaces, empty pieces dropped.
    static func words(_ query: String) -> [String] {
        let folded = SearchFold.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return folded.utf8.split(separator: 0x20).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Search everything for `query`. `people` is nil while the details are still loading.
    static func run(_ query: String, core: SearchCore, people: SearchPeople?, scores: [Int: Int]) -> SearchResults {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = words(query)
        guard !words.isEmpty, words.reduce(0, { $0 + $1.utf16.count }) >= 2 else { return .empty(query) }
        let needles = words.map { Array($0.utf8) }
        let score = { (id: Int) in scores[id] ?? 0 }

        // Sessions: every word in the name or the room.
        let sessions = (0..<core.sessionText.count).filter { core.sessionText.containsAll($0, needles) }

        // People: a name with a word that starts with what was typed comes first
        // ("ogan": Amy Ogan before Marina Kogan), then those with the most papers.
        var authors: [Int] = []
        var affiliations: [Int] = []
        if let people {
            let found = (0..<people.authorText.count).filter { people.authorText.containsAll($0, needles) }
            let mid = found.map { people.authorText.startsWords($0, needles) ? 0 : 1 }
            authors = found.indices.sorted { a, b in
                if mid[a] != mid[b] { return mid[a] < mid[b] }
                let na = people.authors[found[a]].n, nb = people.authors[found[b]].n
                return na != nb ? na > nb : a < b
            }.map { found[$0] }
            affiliations = (0..<people.affiliationText.count)
                .filter { people.affiliationText.containsAll($0, needles) }
                .sorted { a, b in
                    let pa = people.affiliations[a].papers, pb = people.affiliations[b].papers
                    return pa != pb ? pa > pb : a < b
                }
        }

        // Papers: title matches first, then author matches; best score first in
        // each. Award winners whose award (with or without words of the title or
        // the authors) is what was typed are listed apart, and in full. For the
        // award a plural counts too: "best papers", "honorable mentions", "awards".
        let single = words.map { $0.utf16.count > 3 && $0.hasSuffix("s") ? String($0.dropLast()) : $0 }
        var awardHits: [Award: [Bool]] = [:]
        for (award, a) in awardWords {
            let padded = " " + a.words + " "
            awardHits[award] = single.map { padded.contains(" " + $0 + " ") }
        }
        var papers: [(i: Int, rank: Int)] = []
        var winners: [Int] = []
        for (i, p) in core.papers.enumerated() {
            if core.paperText.containsAll(i, needles, limit: p.titleBytes) {
                papers.append((i, 0))
            } else if core.paperText.containsAll(i, needles) {
                papers.append((i, 1))
            } else if let award = p.award, let hits = awardHits[award],
                      needles.indices.allSatisfy({ hits[$0] || core.paperText.contains(i, needles[$0]) }) {
                winners.append(i)
            }
        }
        papers.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            let sa = score(core.papers[a.i].id), sb = score(core.papers[b.i].id)
            return sa != sb ? sa > sb : a.i < b.i
        }
        winners.sort { a, b in
            let ka = core.papers[a].award == .best ? 0 : 1, kb = core.papers[b].award == .best ? 0 : 1
            if ka != kb { return ka < kb }
            let sa = score(core.papers[a].id), sb = score(core.papers[b].id)
            return sa != sb ? sa > sb : a < b
        }

        let anything = !papers.isEmpty || !winners.isEmpty || !sessions.isEmpty || !authors.isEmpty || !affiliations.isEmpty
        let status = anything
            ? [count(papers.count + winners.count, "paper"), count(authors.count, "author"),
               count(affiliations.count, "affiliation"), count(sessions.count, "session")].joined(separator: ", ")
            : "Nothing found for “\(q)”."

        let marks = words.map { Array($0.utf16) }
        var groups: [SearchGroup] = []
        if let people, !affiliations.isEmpty {
            groups.append(SearchGroup(
                heading: affiliations.count > 5 ? "Affiliations (first 5)" : "Affiliations",
                rows: affiliations.prefix(5).map { i in
                    let f = people.affiliations[i]
                    return SearchRow(id: "f:" + f.name, route: .affiliation(f.name), starKey: nil,
                                     title: marked(f.name, marks), sub: nil,
                                     place: count(f.papers, "paper") + " · \(f.people)" + (f.people == 1 ? " person" : " people"),
                                     dot: nil, award: nil)
                }))
        }
        if let people, !authors.isEmpty {
            groups.append(SearchGroup(
                heading: authors.count > 8 ? "Authors (first 8)" : "Authors",
                rows: authors.prefix(8).map { i in
                    let a = people.authors[i]
                    return SearchRow(id: "a\(a.id)", route: .author(a.id), starKey: String(a.id),
                                     title: marked(a.name, marks), sub: nil,
                                     place: [a.inst, count(a.n, "paper")].filter { !$0.isEmpty }.joined(separator: " · "),
                                     dot: nil, award: nil)
                }))
        }
        if !sessions.isEmpty {
            groups.append(SearchGroup(heading: "Sessions", rows: sessions.prefix(12).map { i in
                let s = core.sessions[i]
                return SearchRow(id: s.sid, route: .session(s.sid), starKey: s.sid, title: marked(s.name, marks), sub: nil,
                                 place: [s.when, s.type, s.room].filter { !$0.isEmpty }.joined(separator: " · "),
                                 dot: nil, award: nil)
            }))
        }
        let paperRow = { (i: Int) -> SearchRow in
            let p = core.papers[i]
            let sess = p.session.map { core.sessions[$0] }
            return SearchRow(id: String(p.id), route: .item(p.id), starKey: String(p.id),
                             title: marked(p.title, marks), sub: p.authors.isEmpty ? nil : marked(p.authors, marks),
                             place: sess.map { "\($0.when) · \($0.name)" } ?? "", dot: score(p.id), award: p.award)
        }
        if !papers.isEmpty {
            groups.append(SearchGroup(heading: papers.count > max ? "Papers (first \(max))" : "Papers",
                                      rows: papers.prefix(max).map { paperRow($0.i) }))
        }
        if !winners.isEmpty {
            let first = core.papers[winners[0]].award
            let one = winners.allSatisfy { core.papers[$0].award == first }
            groups.append(SearchGroup(heading: one ? awardWords[first!]!.many : "Award winners",
                                      rows: winners.map(paperRow)))
        }
        return SearchResults(query: query, status: status, groups: groups)
    }

    /// The text with the query's words marked (the website's `marked`). Where
    /// folding changes the text's length (rare), nothing is marked, as there.
    static func marked(_ text: String, _ words: [[UInt16]]) -> AttributedString {
        let units = Array(text.utf16)
        let folded = Array(SearchFold.fold(text).utf16)
        guard folded.count == units.count, !words.isEmpty else { return AttributedString(text) }
        var hit = [Bool](repeating: false, count: units.count)
        for w in words where !w.isEmpty {
            var i = indexOf(w, in: folded, from: 0)
            while let at = i {
                for k in at..<at + w.count { hit[k] = true }
                i = indexOf(w, in: folded, from: at + w.count)
            }
        }
        guard hit.contains(true) else { return AttributedString(text) }
        var out = AttributedString()
        var i = 0
        while i < units.count {
            var j = i
            while j < units.count && hit[j] == hit[i] { j += 1 }
            var piece = AttributedString(String(decoding: units[i..<j], as: UTF16.self))
            if hit[i] { piece.backgroundColor = SearchStyle.mark }
            out.append(piece)
            i = j
        }
        return out
    }

    private static func indexOf(_ w: [UInt16], in text: [UInt16], from: Int) -> Int? {
        guard w.count <= text.count, from <= text.count - w.count else { return nil }
        var i = from
        while i <= text.count - w.count {
            if text[i] == w[0] {
                var k = 1
                while k < w.count && text[i + k] == w[k] { k += 1 }
                if k == w.count { return i }
            }
            i += 1
        }
        return nil
    }
}

enum SearchStyle {
    /// a matched word's highlight (#fff3b0)
    static let mark = Color(hex: 0xfff3b0)
}
