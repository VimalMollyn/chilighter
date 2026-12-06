import Foundation

/// What is starred, in the order the website's Starred page and its CSV export
/// list it (_JS_STARRED and the export in _JS_SETTINGS): session by session in
/// time order, each starred paper under the session it is presented in, by its
/// own time and then its title. A starred session is not listed itself, its
/// papers are; unless it lists nothing at all (a breakfast, a reception), when
/// the session is all there is.
struct StarredListing {
    struct Group {
        let session: Session
        /// The session itself is listed (it is starred and lists nothing).
        let own: Bool
        let papers: [Item]
    }

    let groups: [Group]
    var paperCount: Int { groups.reduce(0) { $0 + $1.papers.count } }
    var sessionCount: Int { groups.filter(\.own).count }

    init(program: Program, starred: Set<String>) {
        var filled = Set<String>()
        var mine: [String: [Item]] = [:]
        for item in program.items {
            filled.insert(item.sid)
            if starred.contains(String(item.id)) { mine[item.sid, default: []].append(item) }
        }
        var groups: [Group] = []
        for session in Self.sessionsInOrder(program) {
            let own = starred.contains(session.id) && !filled.contains(session.id)
            let papers = (mine[session.id] ?? []).sorted { a, b in
                let ta = a.start?.hhmm ?? "", tb = b.start?.hhmm ?? ""
                if ta != tb { return ta < tb }
                return a.title.compare(b.title, locale: Self.collation) == .orderedAscending
            }
            if own || !papers.isEmpty { groups.append(Group(session: session, own: own, papers: papers)) }
        }
        self.groups = groups
    }

    /// The website sorts titles with `localeCompare`; this is the same kind of
    /// comparison (case and accents count for less than letters).
    private static let collation = Locale(identifier: "en")

    /// Sessions as the website's search file lists them: by start, then by name (code point by code point).
    static func sessionsInOrder(_ program: Program) -> [Session] {
        program.sessions.sorted { a, b in
            a.start.raw != b.start.raw ? a.start.raw < b.start.raw
                : a.name.unicodeScalars.lexicographicallyPrecedes(b.name.unicodeScalars)
        }
    }

    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    static let nothing = "Nothing starred yet. Open a paper or a session and tap its star."

    /// The line at the top of the page: "3 papers, 1 event".
    var status: String {
        let papers = paperCount, sessions = sessionCount
        guard papers > 0 || sessions > 0 else { return Self.nothing }
        return [papers > 0 ? Self.count(papers, "paper") : "", sessions > 0 ? Self.count(sessions, "event") : ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
