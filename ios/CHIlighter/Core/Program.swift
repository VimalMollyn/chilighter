import Foundation
import Observation
import os

/// The whole program. The part every screen needs (days, sessions, items,
/// floors) is read from the app's own files before the first screen is drawn
/// and never changes; `details` (abstracts, authors, affiliations) arrives a
/// moment later, read in the background.
///
/// Views get it from the environment: `@Environment(Program.self) private var program`.
@Observable
final class Program {
    /// "CHI 2027"
    let conference: String
    /// The venue's time zone (for calendar entries; nothing else in the app uses real time).
    let timeZone: TimeZone
    /// Where the simulated clock starts unless another time is chosen in Settings.
    let defaultNow: WallTime
    /// The most talks in any paper session: a talk's dash in the Day view is that fraction of the row.
    let talkCols: Int
    /// Says which program this is; scores are made again when it changes.
    let version: String
    let days: [Day]
    /// Every session of the week, in time order.
    let sessions: [Session]
    /// Every item, by id.
    let items: [Item]
    let floors: [Floor]

    private let sessionByID: [String: Session]
    private let itemByID: [Int: Item]
    private let dayByDate: [String: Day]
    private let floorByRoom: [Int: Floor]
    private let dataDir: URL
    @ObservationIgnored private var detailsTask: Task<ProgramDetails?, Never>?

    /// Abstracts, authors and affiliations. nil for the first moments after launch.
    private(set) var details: ProgramDetails?

    // MARK: Loading

    private struct CoreFile: Decodable {
        let conference: String
        let timeZone: String
        let defaultNow: WallTime
        let talkCols: Int
        let version: String
        let days: [Day]
        let sessions: [Session]
        let items: [Item]
        let floors: [Floor]
    }

    /// The program that comes with the app. nil if the app was built without
    /// its data (scripts/build_ios_data.py has not been run).
    static let bundled: Program? = {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Data", isDirectory: true) else { return nil }
        let started = CFAbsoluteTimeGetCurrent()
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("core.json"), options: .mappedIfSafe),
              let file = try? JSONDecoder().decode(CoreFile.self, from: data) else { return nil }
        let program = Program(file, dataDir: dir)
        Logger(subsystem: "com.chilighter.app", category: "program")
            .info("program read in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms")
        return program
    }()

    private init(_ file: CoreFile, dataDir: URL) {
        conference = file.conference
        timeZone = TimeZone(identifier: file.timeZone) ?? .current
        defaultNow = file.defaultNow
        talkCols = file.talkCols
        version = file.version
        days = file.days
        sessions = file.sessions
        items = file.items
        floors = file.floors
        self.dataDir = dataDir
        sessionByID = Dictionary(file.sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        itemByID = Dictionary(file.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        dayByDate = Dictionary(file.days.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        var byRoom: [Int: Floor] = [:]
        for floor in file.floors { for room in floor.rooms { byRoom[room.id] = floor } }
        floorByRoom = byRoom
    }

    /// Starts reading the details in the background. Called once, at launch.
    func loadDetails() {
        guard detailsTask == nil else { return }
        let url = dataDir.appendingPathComponent("details.json")
        let task = Task.detached(priority: .userInitiated) { () -> ProgramDetails? in
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                  let file = try? JSONDecoder().decode(ProgramDetails.File.self, from: data) else { return nil }
            return ProgramDetails(file)
        }
        detailsTask = task
        Task { @MainActor in self.details = await task.value }
    }

    /// The details, waiting for them if they are still being read.
    func loadedDetails() async -> ProgramDetails? {
        if let details { return details }
        loadDetails()
        return await detailsTask?.value
    }

    // MARK: Looking things up

    func session(_ id: String) -> Session? { sessionByID[id] }
    func item(_ id: Int) -> Item? { itemByID[id] }
    func day(_ date: String) -> Day? { dayByDate[date] }
    /// The floor a room is on, if the Map view has it.
    func floor(ofRoom id: Int?) -> Floor? { id.flatMap { floorByRoom[$0] } }

    /// The session an item is presented in.
    func session(of item: Item) -> Session? { sessionByID[item.sid] }
    func sessions(of day: Day) -> [Session] { day.sessions.compactMap { sessionByID[$0] } }
    /// A session's items with their times there, in order.
    func entries(of session: Session) -> [(entry: SessionEntry, item: Item)] {
        session.items.compactMap { e in itemByID[e.id].map { (e, $0) } }
    }
    func items(_ ids: [Int]) -> [Item] { ids.compactMap { itemByID[$0] } }

    /// "2026-04-13", "2026-04-14", ...
    var dayDates: [String] { days.map(\.date) }
    /// The day the Now button goes to: today if it is a conference day,
    /// otherwise the next conference day (the last one once it is all over).
    func nowDay(today: String) -> String {
        if dayByDate[today] != nil { return today }
        return dayDates.first { $0 > today } ?? dayDates.last ?? today
    }

    // MARK: Files

    /// A paper's first page (AVIF), by the name in `Item.thumb`.
    func thumbURL(_ name: String) -> URL? {
        name.isEmpty ? nil : dataDir.appendingPathComponent("thumbs/\(name)")
    }
    /// Our own picture of a floor (WebP, 2000 x 1414, with a title strip across the top), by `Floor.plan`.
    func floorPlanURL(_ plan: String) -> URL? {
        plan.isEmpty ? nil : dataDir.appendingPathComponent("floors/\(plan).webp")
    }
    /// The share of a floor plan's height its title strip takes; the Map view leaves the strip out.
    static let planStrip = 184.0 / 1414.0

    /// The normalised text of every item, which scores are made from
    /// (the website's /chi27/index.json). Read when asked for; not kept.
    func loadIndex() async throws -> RawIndex {
        let url = dataDir.appendingPathComponent("index.json")
        return try await Task.detached(priority: .userInitiated) {
            try JSONDecoder().decode(RawIndex.self, from: Data(contentsOf: url, options: .mappedIfSafe))
        }.value
    }

    /// The example the introduction shows: scores for an imaginary attendee, at a fixed time.
    func loadDemo() -> DemoData? {
        guard let data = try? Data(contentsOf: dataDir.appendingPathComponent("demo.json")) else { return nil }
        return try? JSONDecoder().decode(DemoData.self, from: data)
    }
}

/// Abstracts, authors and affiliations (Data/details.json).
final class ProgramDetails: @unchecked Sendable {
    struct File: Decodable {
        let contents: [ItemDetails]
        let authors: [Author]
        let affiliations: [Affiliation]
    }

    /// Every author of the program, in the order of their first item.
    let authors: [Author]
    let affiliations: [Affiliation]
    private let itemByID: [Int: ItemDetails]
    private let authorByID: [Int: Author]
    private let affiliationByKey: [String: Affiliation]

    init(_ file: File) {
        authors = file.authors
        affiliations = file.affiliations
        itemByID = Dictionary(file.contents.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        authorByID = Dictionary(file.authors.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        affiliationByKey = Dictionary(file.affiliations.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// An item's abstract and its authors with their affiliations.
    func item(_ id: Int) -> ItemDetails? { itemByID[id] }
    func author(_ id: Int) -> Author? { authorByID[id] }
    /// By name, in any case ("Carnegie Mellon University").
    func affiliation(_ name: String) -> Affiliation? {
        affiliationByKey[name.trimmingCharacters(in: .whitespaces).lowercased()]
    }
}

/// Data/index.json: one entry per item, in the order of `ids`. All text is
/// already normalised (lower case, accents and plurals folded, see _norm_text
/// in apps/chi27.py).
struct RawIndex: Decodable, Sendable {
    let ids: [Int]
    /// titles
    let t: [String]
    /// abstracts
    let a: [String]
    /// strong fields, joined by "|": each author's name and each affiliation
    let m: [String]
    /// weak fields, joined by "|": the session's name, the kind of content, the award
    let x: [String]
}

/// Data/demo.json
struct DemoData: Decodable {
    let now: String
    let keywords: [String]
    private let scores: [String: Int]

    /// item id -> score, 0-100
    var scoresByID: [Int: Int] {
        Dictionary(scores.compactMap { k, v in Int(k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }
}
