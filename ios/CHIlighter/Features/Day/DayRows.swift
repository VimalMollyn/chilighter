import Foundation

/// A day's sessions as the Day view lists them (the site's _day_list), worked
/// out once per day and kept: grouped by start time, each row with the text
/// the page filter looks in.
struct DayGroup: Identifiable {
    let start: WallTime
    let rows: [DayRow]
    /// The latest a session of the group runs to (the Now line goes above the
    /// first group with a session still running or to come).
    let end: WallTime

    var id: String { start.raw }
}

struct DayRow: Identifiable {
    let session: Session
    let items: [Item]
    /// Everything written on the row, plus the titles of its items (which the
    /// site carries as each dash's `title`), in lower case.
    let text: String

    var id: String { session.id }
    /// A session's row ends when it does (or when it starts, if it has no end).
    var end: WallTime { max(session.start, session.end) }
}

enum DayRows {
    /// The most dashes a row draws: two rows on the widest screen; the rest are clipped anyway.
    static let maxSlots = 80
    /// More items than this: a grid of equal dashes.
    static let gridSlots = 8

    @MainActor private static var cache: [String: [DayGroup]] = [:]

    @MainActor
    static func of(_ date: String, in program: Program) -> [DayGroup] {
        let key = "\(ObjectIdentifier(program).hashValue)/\(date)"
        if let groups = cache[key] { return groups }
        let groups = make(program.day(date).map(program.sessions(of:)) ?? [], program: program)
        cache[key] = groups
        return groups
    }

    static func make(_ sessions: [Session], program: Program) -> [DayGroup] {
        var groups: [DayGroup] = []
        var current: [DayRow] = []
        func close() {
            guard let first = current.first else { return }
            groups.append(DayGroup(start: first.session.start, rows: current,
                                   end: current.map(\.end).max() ?? first.end))
            current = []
        }
        for session in sessions {
            if let last = current.last, last.session.start != session.start { close() }
            let items = program.items(session.itemIDs)
            current.append(DayRow(session: session, items: items, text: filterText(session, items: items)))
        }
        close()
        return groups
    }

    /// The page filter's rule (PageFilter), on text already in lower case so
    /// that typing does not lower-case every row's text again: every word
    /// typed must appear somewhere in it.
    static func words(_ query: String) -> [String] {
        query.lowercased().split(separator: " ").map(String.init)
    }
    static func matches(_ text: String, _ words: [String]) -> Bool {
        words.allSatisfy { text.contains($0) }
    }

    /// What the page filter matches a row against, as the site builds it: the
    /// row's text as the browser has it (the time, kind and room run together,
    /// then the name and the count), then the titles of its dashes.
    static func filterText(_ session: Session, items: [Item]) -> String {
        var text = session.start.hhmm + session.kind + session.room + " " + session.name
        if items.count > 24 { text += " \(items.count) total" }
        text += " " + items.prefix(maxSlots).map(\.title).joined(separator: " ")
        return text.lowercased()
    }
}
