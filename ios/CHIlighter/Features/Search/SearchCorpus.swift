import Foundation

// What Search looks through: the website downloads it as /chi27/search.json
// (built by the Python at the _SEARCH_GZ block); here it is made from the
// program already in memory, once, off the main thread, with every piece of
// text folded ahead of time so that a keystroke only has to compare bytes.

/// The website's `fold`: lower case, then accents taken off ("García" -> "garcia").
enum SearchFold {
    static func fold(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for u in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars
        where !(0x300...0x36F).contains(u.value) {
            out.append(u)
        }
        return String(out)
    }
}

/// Folded texts laid end to end in one buffer, so that looking through
/// thousands of them is one pass over memory. A word is in a text when its
/// UTF-8 bytes are: the same answer as the website's `indexOf` on the same
/// text, as UTF-8 never matches part of a character.
struct FoldedTexts: Sendable {
    private(set) var bytes: [UInt8] = []
    private(set) var starts: [Int] = [0]

    var count: Int { starts.count - 1 }

    mutating func append(_ folded: String) {
        bytes.append(contentsOf: folded.utf8)
        starts.append(bytes.count)
    }

    /// Whether every word is somewhere in text `i`; `limit` looks only at its first so many bytes.
    func containsAll(_ i: Int, _ words: [[UInt8]], limit: Int? = nil) -> Bool {
        let from = starts[i]
        let to = limit.map { min(starts[i + 1], from + $0) } ?? starts[i + 1]
        return bytes.withUnsafeBufferPointer { buf in
            words.allSatisfy { Self.find($0, in: buf, from: from, to: to) != nil }
        }
    }

    /// Whether word `w` is somewhere in text `i`.
    func contains(_ i: Int, _ w: [UInt8]) -> Bool {
        bytes.withUnsafeBufferPointer { Self.find(w, in: $0, from: starts[i], to: starts[i + 1]) != nil }
    }

    /// The website's `starts` for People: every word appears at least once at
    /// the start of a word of the text (at its very start, or after anything
    /// that is not a-z or 0-9).
    func startsWords(_ i: Int, _ words: [[UInt8]]) -> Bool {
        let from = starts[i], to = starts[i + 1]
        return bytes.withUnsafeBufferPointer { buf in
            words.allSatisfy { w in
                var at = from
                while let hit = Self.find(w, in: buf, from: at, to: to) {
                    if hit == from || !Self.isWordByte(buf[hit - 1]) { return true }
                    at = hit + 1
                }
                return false
            }
        }
    }

    private static func isWordByte(_ c: UInt8) -> Bool {
        (c >= 0x61 && c <= 0x7A) || (c >= 0x30 && c <= 0x39)
    }

    /// Where `needle` first is in buf[from..<to], as an index into buf.
    private static func find(_ needle: [UInt8], in buf: UnsafeBufferPointer<UInt8>, from: Int, to: Int) -> Int? {
        let n = needle.count
        guard n > 0, to - from >= n, let base = buf.baseAddress else { return nil }
        return needle.withUnsafeBufferPointer { nb -> Int? in
            guard let hit = memmem(base + from, to - from, nb.baseAddress!, n) else { return nil }
            return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
        }
    }
}

/// Sessions and papers: everything Search needs from the program itself.
struct SearchCore: Sendable {
    struct SessionInfo: Sendable {
        let sid: String
        let name: String
        /// "Thu 09:00"
        let when: String
        let room: String
        /// the short kind ("Keynote", "Paper", ...)
        let type: String
    }
    struct PaperInfo: Sendable {
        let id: Int
        let title: String
        /// every author, joined by ", "
        let authors: String
        /// its session, an index into `sessions`
        let session: Int?
        let award: Award?
        /// the folded title's length in bytes: the title is the start of its text
        let titleBytes: Int
    }

    /// In the website's order: by start time, then by name.
    let sessions: [SessionInfo]
    /// folded name + " " + room
    let sessionText: FoldedTexts
    /// By id, as on the website.
    let papers: [PaperInfo]
    /// folded title + " " + folded authors (the website's `p.tt + ' ' + p.ta`)
    let paperText: FoldedTexts

    init(sessions all: [Session], items: [Item]) {
        let ordered = all.sorted { a, b in
            a.start.raw != b.start.raw ? a.start.raw < b.start.raw : Self.codePointsBefore(a.name, b.name)
        }
        var index: [String: Int] = [:]
        var sessions: [SessionInfo] = []
        var sessionText = FoldedTexts()
        for (i, s) in ordered.enumerated() {
            index[s.id] = i
            sessions.append(SessionInfo(sid: s.id, name: s.name, when: s.start.dayAndTime, room: s.room, type: s.kind))
            sessionText.append(SearchFold.fold(s.name + " " + s.room))
        }
        var papers: [PaperInfo] = []
        var paperText = FoldedTexts()
        for item in items.sorted(by: { $0.id < $1.id }) {
            let title = SearchFold.fold(item.title)
            let authors = item.authors.joined(separator: ", ")
            papers.append(PaperInfo(id: item.id, title: item.title, authors: authors, session: index[item.sid],
                                award: item.award, titleBytes: title.utf8.count))
            paperText.append(title + " " + SearchFold.fold(authors))
        }
        self.sessions = sessions
        self.sessionText = sessionText
        self.papers = papers
        self.paperText = paperText
    }

    /// Python sorts names by code point; so does this (Swift's own `<` does not quite).
    static func codePointsBefore(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)
    }
}

/// Authors and affiliations, from `program.details` (which arrives a moment after launch).
struct SearchPeople: Sendable {
    struct Person: Sendable {
        let id: Int
        let name: String
        /// their affiliations, joined by "; "
        let inst: String
        /// how many papers
        let n: Int
    }
    struct Place: Sendable {
        let name: String
        let papers: Int
        let people: Int
    }

    /// In program order (of each one's first paper), as on the website.
    let authors: [Person]
    let authorText: FoldedTexts
    let affiliations: [Place]
    let affiliationText: FoldedTexts

    init(_ details: ProgramDetails) {
        var authorText = FoldedTexts()
        authors = details.authors.map { a in
            authorText.append(SearchFold.fold(a.name))
            return Person(id: a.id, name: a.name, inst: a.insts.joined(separator: "; "), n: a.items.count)
        }
        var affiliationText = FoldedTexts()
        affiliations = details.affiliations.map { f in
            affiliationText.append(SearchFold.fold(f.name))
            return Place(name: f.name, papers: f.items.count, people: f.people.count)
        }
        self.authorText = authorText
        self.affiliationText = affiliationText
    }
}

/// Made once for the life of the app, the first time Search is opened.
@MainActor
final class SearchCorpusCache {
    static let shared = SearchCorpusCache()
    private var core: Task<SearchCore, Never>?
    private var people: Task<SearchPeople, Never>?

    func core(_ program: Program) async -> SearchCore {
        if let core { return await core.value }
        let sessions = program.sessions, items = program.items
        let task = Task.detached(priority: .userInitiated) { SearchCore(sessions: sessions, items: items) }
        core = task
        return await task.value
    }

    func people(_ details: ProgramDetails) async -> SearchPeople {
        if let people { return await people.value }
        let task = Task.detached(priority: .userInitiated) { SearchPeople(details) }
        people = task
        return await task.value
    }
}
