import Foundation
import Observation

/// The colour a score gets.
enum Tier: Int, Comparable {
    /// grey: nothing matched (or below the first cut-off)
    case low
    /// yellow
    case mild
    /// orange
    case warm
    /// red
    case hot

    static func < (a: Tier, b: Tier) -> Bool { a.rawValue < b.rawValue }
}

/// Everything personal: stars, the profile, scores and settings. It all stays
/// on the device, in one small file (Application Support/state.json), written
/// a moment after anything changes.
///
/// Views get it from the environment: `@Environment(UserStore.self) private var user`.
/// The introduction's example week has a store of its own (`UserStore(demo:)`),
/// which is never saved.
@MainActor
@Observable
final class UserStore {
    nonisolated static let defaultTiers = [10, 40, 70]

    private struct Saved: Codable {
        var starred: [String] = []
        var profile: Profile?
        var papers: PaperVector?
        var scores: [Int: Int] = [:]
        var scoresVersion = ""
        var tiers = UserStore.defaultTiers
        var calendar = ""
    }

    // MARK: Stars

    /// Starred things, in one set: item ids ("12345"), plus a key for each group
    /// starred as a whole: a session's id ("s12", "e345"), "a<person id>", "f:<affiliation in lower case>".
    private(set) var starred: Set<String> { didSet { changed() } }

    func isStarred(_ key: String) -> Bool { starred.contains(key) }
    func isStarred(_ id: Int) -> Bool { starred.contains(String(id)) }

    /// Star or unstar one item.
    func toggleStar(_ id: Int) {
        let key = String(id)
        if starred.contains(key) { starred.remove(key) } else { starred.insert(key) }
    }

    /// The star at the top of a session, an author or an affiliation covers every
    /// item listed there: starring or unstarring it does the same to each of them.
    func setStarred(_ on: Bool, group key: String, members: [Int]) {
        var s = starred
        for k in [key] + members.map(String.init) {
            if on { s.insert(k) } else { s.remove(k) }
        }
        starred = s
    }

    func toggleStar(group key: String, members: [Int]) {
        setStarred(!starred.contains(key), group: key, members: members)
    }

    /// The ids of the starred items (not the groups).
    var starredItemIDs: Set<Int> { Set(starred.compactMap { Int($0) }) }

    // MARK: Scores

    /// item id -> 0...100 (shown as 0.0-10.0). Items nothing matched are absent.
    /// Made by the scoring engine in Settings from the profile below.
    private(set) var scores: [Int: Int] { didSet { changed() } }
    /// The program (`Program.version`) the scores were made for.
    private(set) var scoresVersion: String

    var hasScores: Bool { !scores.isEmpty }
    func score(_ id: Int) -> Int { scores[id] ?? 0 }
    /// A stripe on the timetable stands for a whole session: its best item's score.
    func bestScore(_ ids: [Int]) -> Int { ids.reduce(0) { max($0, scores[$1] ?? 0) } }
    /// "7.3": the score out of ten, as shown on a paper's card.
    func scoreText(_ id: Int) -> String { Self.scoreText(score(id)) }
    static func scoreText(_ score: Int) -> String { String(format: "%.1f", Double(score) / 10) }

    func setScores(_ new: [Int: Int], version: String) {
        scoresVersion = version
        scores = new
    }

    /// Where yellow, orange and red start on the 0-100 scale (10, 40, 70 unless
    /// moved in Settings > Advanced options). Always three, in order, in whole points.
    private(set) var tiers: [Int] { didSet { changed() } }

    /// Move the cut-offs. Anything that is not three values in order within 0...100 is ignored.
    func setTiers(_ new: [Int]) {
        guard Self.validTiers(new), new != tiers else { return }
        tiers = new
    }
    private static func validTiers(_ t: [Int]) -> Bool {
        t.count == 3 && t[0] <= t[1] && t[1] <= t[2] && t.allSatisfy { (0...100).contains($0) }
    }

    func tier(score v: Int) -> Tier {
        guard v > 0 else { return .low }
        return v >= tiers[2] ? .hot : v >= tiers[1] ? .warm : v >= tiers[0] ? .mild : .low
    }
    func tier(_ id: Int) -> Tier { tier(score: score(id)) }

    // MARK: Profile

    /// Who the person said they are, and their keywords. nil until the
    /// introduction has been finished or skipped: that is how the app knows
    /// to show it.
    var profile: Profile? { didSet { changed() } }
    /// Their own papers as weighted terms (see PaperVector); nil if they have none.
    var papers: PaperVector? { didSet { changed() } }
    var isFirstRun: Bool { profile == nil }

    // MARK: Settings

    /// Which calendar the Calendar button on a paper adds to: "" (ask each time),
    /// "apple", "google", "ms365", "outlookcom", "yahoo" or "ical".
    var calendar: String { didSet { changed() } }

    /// Forget everything kept on this device. (The simulated clock has its own reset.)
    func reset() {
        let blank = Saved()
        starred = []
        scores = blank.scores
        scoresVersion = blank.scoresVersion
        tiers = blank.tiers
        profile = nil
        papers = nil
        calendar = blank.calendar
        saveNow()
    }

    // MARK: Keeping it

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var loading = true

    /// The store kept on this device.
    convenience init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.init(fileURL: dir.appendingPathComponent("state.json"))
    }

    /// A store that is never saved, holding example scores only (the introduction's little phone).
    convenience init(demo scores: [Int: Int]) {
        self.init(fileURL: nil)
        self.scores = scores
        self.profile = Profile()
    }

    init(fileURL: URL?) {
        self.fileURL = fileURL
        var saved = Saved()
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let read = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = read
        }
        starred = Set(saved.starred)
        profile = saved.profile
        papers = saved.papers
        scores = saved.scores
        scoresVersion = saved.scoresVersion
        tiers = Self.validTiers(saved.tiers) ? saved.tiers : Self.defaultTiers
        calendar = saved.calendar
        loading = false
    }

    private func changed() {
        guard !loading, fileURL != nil else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    /// Write at once (the app is going to the background).
    func saveNow() {
        pending?.cancel()
        pending = nil
        guard let fileURL else { return }
        let saved = Saved(starred: starred.sorted(), profile: profile, papers: papers, scores: scores,
                          scoresVersion: scoresVersion, tiers: tiers, calendar: calendar)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
