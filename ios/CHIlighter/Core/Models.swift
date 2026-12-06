import Foundation

// The program as the app reads it from Data/core.json and Data/details.json
// (both made by scripts/build_ios_data.py from the same data the website uses).

/// A time on the venue's clock, to the minute: "2026-04-15T11:00".
/// Times are compared as text, exactly as the website compares them.
struct WallTime: Hashable, Comparable, Codable, CustomStringConvertible {
    let raw: String

    init(_ raw: String) { self.raw = raw }
    init(day: String, minutes: Int) {
        let m = max(0, min(24 * 60 - 1, minutes))
        self.raw = day + "T" + String(format: "%02d:%02d", m / 60, m % 60)
    }
    init(from decoder: Decoder) throws { raw = try decoder.singleValueContainer().decode(String.self) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(raw)
    }

    static func < (a: WallTime, b: WallTime) -> Bool { a.raw < b.raw }
    var description: String { raw }

    /// Whether `text` is written the way a time must be: "YYYY-MM-DDTHH:MM".
    static func isValid(_ text: String) -> Bool {
        let u = Array(text.utf8)
        guard u.count == 16 else { return false }
        for (i, c) in u.enumerated() {
            switch i {
            case 4, 7: if c != UInt8(ascii: "-") { return false }
            case 10: if c != UInt8(ascii: "T") { return false }
            case 13: if c != UInt8(ascii: ":") { return false }
            default: if c < UInt8(ascii: "0") || c > UInt8(ascii: "9") { return false }
            }
        }
        return true
    }

    /// "2026-04-15"
    var day: String { String(raw.prefix(10)) }
    /// "11:00" (24-hour)
    var hhmm: String { String(raw.suffix(5)) }
    var hour: Int { Int(raw.dropFirst(11).prefix(2)) ?? 0 }
    var minute: Int { Int(raw.suffix(2)) ?? 0 }
    /// Minutes since midnight.
    var minutes: Int { hour * 60 + minute }
    /// "11:00 AM"
    var ampm: String { "\(hour % 12 == 0 ? 12 : hour % 12):\(raw.suffix(2)) \(hour < 12 ? "AM" : "PM")" }
    /// "Wed"
    var weekday: String { CalendarDay.weekday(day) }
    /// "Wed 11:00"
    var dayAndTime: String { "\(weekday) \(hhmm)" }

    func adding(minutes delta: Int) -> WallTime { WallTime(day: day, minutes: minutes + delta) }
}

/// Names for a "YYYY-MM-DD" day, worked out by arithmetic (no time zones involved).
enum CalendarDay {
    private static let short = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private static let long = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let months = ["January", "February", "March", "April", "May", "June", "July", "August",
                                 "September", "October", "November", "December"]

    static func parts(_ day: String) -> (y: Int, m: Int, d: Int) {
        let p = day.split(separator: "-").map { Int($0) ?? 0 }
        return p.count == 3 ? (p[0], p[1], p[2]) : (2000, 1, 1)
    }
    private static func index(_ day: String) -> Int {
        var (y, m, d) = parts(day)
        let t = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
        if m < 3 { y -= 1 }
        return ((y + y / 4 - y / 100 + y / 400 + t[max(0, min(11, m - 1))] + d) % 7 + 7) % 7
    }
    /// "Wed"
    static func weekday(_ day: String) -> String { short[index(day)] }
    /// "Wednesday"
    static func weekdayLong(_ day: String) -> String { long[index(day)] }
    /// "April"
    static func month(_ day: String) -> String { months[max(0, min(11, parts(day).m - 1))] }
    /// "April 15"
    static func monthDay(_ day: String) -> String { "\(month(day)) \(parts(day).d)" }
    /// "Wed, April 15" (a day's card on the week view)
    static func title(_ day: String) -> String { "\(weekday(day)), \(monthDay(day))" }
    /// "Wed 15"
    static func short(_ day: String) -> String { "\(weekday(day)) \(parts(day).d)" }
}

enum Award: String, Codable, Hashable {
    case best, hm

    /// "Best Paper" / "Honorable Mention"
    var label: String { self == .best ? "Best Paper" : "Honorable Mention" }
}

/// One thing in the program: a paper, a poster, a workshop, a keynote...
struct Item: Identifiable, Hashable, Decodable {
    let id: Int
    let title: String
    /// "Paper", "Journals", "Posters", "Workshop", ...
    let type: String
    /// Display names, in order.
    let authors: [String]
    /// "10.1145/3772318.3793420", or "" if it has none.
    let doi: String
    /// File name of its first page in Data/thumbs, or "".
    let thumb: String
    let award: Award?
    /// The session it is presented in (an item listed in several sessions: the smallest).
    let sid: String
    /// Its own time in that session; nil where items have no times of their own (posters, demos).
    let start: WallTime?
    let end: WallTime?

    private enum Keys: String, CodingKey { case id, title, type, authors, doi, thumb, award, sid, start, end }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(Int.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        type = try c.decode(String.self, forKey: .type)
        authors = try c.decode([String].self, forKey: .authors)
        doi = try c.decode(String.self, forKey: .doi)
        thumb = try c.decode(String.self, forKey: .thumb)
        award = Award(rawValue: try c.decode(String.self, forKey: .award))
        sid = try c.decode(String.self, forKey: .sid)
        start = c.wallTime(.start)
        end = c.wallTime(.end)
    }

    var hasThumb: Bool { !thumb.isEmpty }
    /// The paper's PDF at the ACM Digital Library, if it has a DOI.
    var pdfURL: URL? { doi.isEmpty ? nil : URL(string: "https://dl.acm.org/doi/pdf/\(doi)") }
    var doiURL: URL? { doi.isEmpty ? nil : URL(string: "https://doi.org/\(doi)") }
    /// The key it is starred under.
    var starKey: String { String(id) }
    /// "A, B, C" - more than six authors become the first six, et al.
    var authorLine: String {
        authors.count > 6 ? authors.prefix(6).joined(separator: ", ") + ", et al." : authors.joined(separator: ", ")
    }
}

/// An item's place in one session, with its time there.
struct SessionEntry: Identifiable, Hashable, Decodable {
    let id: Int
    let start: WallTime?
    let end: WallTime?

    private enum Keys: String, CodingKey { case id, start, end }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(Int.self, forKey: .id)
        start = c.wallTime(.start)
        end = c.wallTime(.end)
    }

    /// "11:39–11:51", "11:39", or "" (as on a paper's card in its session).
    var timeText: String {
        guard let start else { return "" }
        guard let end, end > start else { return start.hhmm }
        return "\(start.hhmm)–\(end.hhmm)"
    }
}

struct Session: Identifiable, Hashable, Decodable {
    /// "s12" (a session) or "e345" (an event). Also the key it is starred under.
    let id: String
    let name: String
    let start: WallTime
    let end: WallTime
    /// The room's name, or "".
    let room: String
    let roomId: Int?
    /// Whether the Map view has a floor for its room.
    let hasMap: Bool
    /// The kind of its items: "Paper", "Posters", "Workshop", "Plenary and Keynote", "Event", ...
    let type: String
    /// The same, short enough for a label: "Keynote", "Demos", "SRC", ...
    let kind: String
    let items: [SessionEntry]

    var day: String { start.day }
    var isTalks: Bool { type == "Paper" || type == "Journals" }
    var itemIDs: [Int] { items.map(\.id) }
    /// "Wed 11:15–12:45" (or "Wed 11:15")
    var whenText: String {
        end > start ? "\(start.dayAndTime)–\(end.hhmm)" : start.dayAndTime
    }
}

/// One session in a block of the week view's timetable.
struct HeatColumn: Hashable, Decodable {
    enum Kind: String, Decodable {
        /// a column of cells, one per talk
        case talks
        /// one long stripe for the whole session (workshop, panel, keynote...): coloured by its best item
        case stripe
        /// a patch of little squares, one per item (posters, demos, long sessions)
        case tiles
    }
    let sid: String
    let kind: Kind
    let ids: [Int]
    /// tiles only: squares per column, the gap between them in points, and the patch's share of the width
    let rows: Int?
    let gap: Double?
    let grow: Double?
}

/// One time block of a day's timetable: everything that starts at the same time.
struct HeatBlock: Hashable, Decodable {
    let start: WallTime
    let end: WallTime
    /// How many cells tall the block is.
    let rows: Int
    /// "9:00 AM" beside its first row and "10:20 AM" beside its last ("" if it has one row).
    let startLabel: String
    let endLabel: String
    /// What the block is, in a few words: "Papers", "Posters · Demos", a keynote's title.
    let label: String
    let cols: [HeatColumn]
}

struct Day: Identifiable, Hashable, Decodable {
    /// "2026-04-15"
    let date: String
    let start: WallTime
    let end: WallTime
    /// Session ids, in time order.
    let sessions: [String]
    let heat: [HeatBlock]

    var id: String { date }
    var itemCount: Int { heat.reduce(0) { $0 + $1.cols.reduce(0) { $0 + $1.ids.count } } }
}

struct FloorRoom: Identifiable, Hashable, Decodable {
    let id: Int
    let name: String
    /// Where the room is on the floor's plan as shown (the page without its title strip):
    /// fractions of its width and height. nil if we do not know.
    let pin: [Double]?
}

struct Floor: Identifiable, Hashable, Decodable {
    let id: Int
    let name: String
    /// Name of our own picture of the floor in Data/floors ("p1" -> p1.webp), or "".
    let plan: String
    /// The program export's picture (a web address), used only where we have none of our own.
    let img: String
    /// Its rooms, in the order to list them.
    let rooms: [FloorRoom]
}

// MARK: - Details (Data/details.json)

struct Person: Identifiable, Hashable, Decodable {
    let id: Int
    let name: String
    /// Every institution listed for this author on this paper.
    let insts: [String]
}

struct ItemDetails: Decodable {
    let id: Int
    let abstract: String
    let people: [Person]
}

struct Author: Identifiable, Hashable, Decodable {
    let id: Int
    let name: String
    /// Every affiliation on any of their papers, the one on most papers first.
    let insts: [String]
    /// Their items, in program order.
    let items: [Int]
    /// The key all of their papers are starred under.
    var starKey: String { "a\(id)" }
}

struct Affiliation: Identifiable, Hashable, Decodable {
    let name: String
    /// Its items, in program order.
    let items: [Int]
    /// [person id, number of papers], most papers first.
    let people: [[Int]]

    var id: String { key }
    /// What it is looked up by: its name in lower case.
    var key: String { name.lowercased() }
    /// The key all of its papers are starred under.
    var starKey: String { "f:" + key }
}

private extension KeyedDecodingContainer {
    /// A time that is written "" where there is none.
    func wallTime(_ key: Key) -> WallTime? {
        guard let s = try? decode(String.self, forKey: key), !s.isEmpty else { return nil }
        return WallTime(s)
    }
}
