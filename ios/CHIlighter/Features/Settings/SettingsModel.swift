import Foundation
import Observation

/// What the Settings page and the introduction do with the profile: finding
/// the person, their keywords, matching the program. The website's settings
/// script (apps/chi27.py, _JS_SETTINGS) for these parts, with its state kept
/// here instead of in the page. One lives as long as the screen that made it,
/// and with it the scoring index (several megabytes), which is let go after.
@MainActor
@Observable
final class SettingsModel {
    struct Status: Equatable {
        var text = ""
        var error = false
        static let none = Status()
    }
    enum Step: Int { case intro, you, keywords }

    @ObservationIgnored let user: UserStore
    @ObservationIgnored let program: Program
    @ObservationIgnored let openAlex: OpenAlex

    /// The profile being edited (stored in `user.profile` by save()).
    private(set) var profile: Profile
    /// Nothing was stored yet when this opened (someone new, in the introduction).
    @ObservationIgnored let firstRun: Bool
    /// This is the introduction rather than Settings.
    @ObservationIgnored let obOn: Bool
    @ObservationIgnored private var introDone = false

    // The keywords card
    /// Matching papers per keyword; nil while matching (the chips then show no numbers).
    private(set) var counts: [Int]?
    /// The line under the keywords ("Matching…", "N of M papers are highlighted for you.").
    private(set) var kwCount = ""
    /// What the keywords card says while it is empty, if there is something to explain.
    @ObservationIgnored private var kwNote = ""
    var kwInput = ""

    // Finding the person
    private(set) var whoQuery = ""
    private(set) var whoStatus = Status.none
    private(set) var orcidQuery = ""
    private(set) var orcidStatus = Status.none
    /// The names listed under the search box, best first.
    private(set) var results: [OpenAlex.Person] = []
    /// "Show more" was pressed for the name now typed.
    var whoOpen = false
    /// The list's last row searches beyond HCI.
    private(set) var widerOffered = false
    private(set) var widerBusy = false

    // The introduction
    private(set) var step = Step.intro
    /// "Use my ORCID iD instead" was pressed.
    var orcidOpen = false

    /// names listed at first; the rest are behind "Show more"
    static let shown = 10

    init(user: UserStore, program: Program, onboarding: Bool, openAlex: OpenAlex = .live) {
        self.user = user
        self.program = program
        self.openAlex = openAlex
        firstRun = user.profile == nil
        obOn = onboarding
        profile = user.profile ?? Profile()
        refresh()
        rereadPapers()
    }

    // MARK: The scoring index (the site's indexPromise: once per visit to this page)

    @ObservationIgnored private var indexTask: Task<ScoringIndex, Error>?

    private func index() async throws -> ScoringIndex {
        if indexTask == nil {
            let program = program
            indexTask = Task { try await ScoringIndex.load(program) }
        }
        do { return try await indexTask!.value } catch {
            indexTask = nil
            throw error
        }
    }

    private var vec: PaperVector? { user.papers.flatMap { $0.isEmpty ? nil : $0 } }

    // MARK: Keeping the profile

    // (Not while the introduction is being shown to someone new who has entered
    // nothing yet: a stored profile is how the app knows the introduction has
    // been seen, so leaving half-way must not store one. It is stored when the
    // introduction is finished or skipped.)
    private func save() {
        let blank = profile.author == nil && profile.keywords.isEmpty
        if firstRun && blank && !introDone && obOn { return }
        if user.profile != profile { user.profile = profile }
    }

    @ObservationIgnored private var scoreTask: Task<Void, Never>?
    @ObservationIgnored private var scoreSeq = 0

    /// Store the profile and match the program again.
    func refresh() {
        save()
        counts = nil
        scoreTask?.cancel()
        scoreSeq += 1
        let seq = scoreSeq
        let vec = vec
        if profile.keywords.isEmpty && vec == nil {
            user.setScores([:], version: program.version)
            kwCount = kwNote.isEmpty ? "Add keywords to highlight matching papers." : kwNote
            return
        }
        kwCount = "Matching…"
        let keywords = profile.keywords, muted = profile.muted, coloured = user.tiers[0]
        scoreTask = Task {
            do {
                let ix = try await index()
                let res = await Task.detached(priority: .userInitiated) {
                    Scoring.timedScores(ix, keywords, vec, muted, coloured: coloured)
                }.value
                guard seq == scoreSeq else { return }
                user.setScores(res.scores, version: program.version)
                counts = res.counts
                kwCount = "\(res.matched) of \(res.total) papers are highlighted for you."
            } catch {
                guard seq == scoreSeq else { return }
                kwCount = "Could not load the programme to match against. Check your connection and try again."
            }
        }
    }

    // MARK: Keywords

    func removeKeyword(at i: Int) {
        guard profile.keywords.indices.contains(i) else { return }
        let kw = profile.keywords.remove(at: i)
        // (one made from their papers: papers about it are lowered from now on, see computeScores)
        if kw.auto && vec != nil { profile.muted = (profile.muted ?? []) + [Scoring.norm(kw.k)] }
        refresh()
    }

    func clearKeywords() {
        profile.keywords = []
        profile.muted = []
        refresh()
    }

    /// The add box: several keywords at once, separated by commas.
    func addKeywords() {
        for part in kwInput.split(separator: ",", omittingEmptySubsequences: false) {
            let k = Scoring.jsTrim(String(part)).replacingOccurrences(of: " +", with: " ", options: .regularExpression)
            if k.isEmpty { continue }
            let key = Scoring.norm(k)
            if key.isEmpty || profile.keywords.contains(where: { Scoring.norm($0.k) == key }) { continue }
            profile.keywords.append(Keyword(k: k, auto: false))
            // (asked for after all: no longer "not me")
            if let muted = profile.muted { profile.muted = muted.filter { $0 != key } }
        }
        kwInput = ""
        refresh()
    }

    // MARK: Finding the person

    /// The person picked: forget them and the keywords made from their papers.
    func removePicked() {
        profile.author = nil
        profile.keywords = profile.keywords.filter { !$0.auto }
        profile.muted = []
        user.papers = nil
        refresh()
    }

    @ObservationIgnored private var whoTimer: Task<Void, Never>?
    @ObservationIgnored private var whoTask: Task<Void, Never>?
    @ObservationIgnored private var whoSeq = 0
    /// What the list shows so far, and for which search (the "search every field" row adds to it).
    @ObservationIgnored private var all: [OpenAlex.Person] = []
    @ObservationIgnored private var allQuery = ""
    @ObservationIgnored private var allSeq = 0
    /// The fuller searches already asked, once per name and kind, kept while this page is open.
    @ObservationIgnored private var deepSeen: [String: Task<[OpenAlex.Person], Error>] = [:]

    private func status(_ text: String, error: Bool = false) { whoStatus = Status(text: text, error: error) }
    private func orcidSay(_ text: String, error: Bool = false) { orcidStatus = Status(text: text, error: error) }

    /// Typing in the name box: look up a moment after the typing stops.
    func typeWho(_ text: String) {
        whoQuery = text
        whoTimer?.cancel()
        whoTimer = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            lookup()
        }
    }

    /// Return in the name box.
    func submitWho() {
        whoTimer?.cancel()
        lookup()
    }

    private func showResults(_ found: [OpenAlex.Person], wider: Bool) {
        results = found
        widerOffered = wider
        widerBusy = false
    }

    private func searchDeep(_ q: String, hci: Bool) async throws -> [OpenAlex.Person] {
        let k = (hci ? "hci " : "all ") + Scoring.plain(q)
        if deepSeen[k] == nil {
            let openAlex = openAlex
            deepSeen[k] = Task { try await openAlex.searchDeep(q, hci: hci) }
        }
        return try await deepSeen[k]!.value
    }

    func lookup() {
        let q = Scoring.jsTrim(whoQuery)
        whoSeq += 1
        let seq = whoSeq                       // ignore answers to older keystrokes
        if q.range(of: "scholar\\.google\\.", options: [.regularExpression, .caseInsensitive]) != nil {
            results = []
            status("Google Scholar links cannot be read from here. Type your name instead.", error: true)
            return
        }
        if let id = OpenAlex.orcid(in: q) {    // a pasted ORCID iD still works
            status("")
            showResults([OpenAlex.Person(key: "orcid:" + id, name: "ORCID " + id,
                                         sub: "Use the papers linked to this ORCID iD")], wider: false)
            return
        }
        whoTask?.cancel()
        whoOpen = false
        if q.utf16.count < 3 { results = []; status(""); return }
        let openAlex = openAlex
        whoTask = Task {
            let found: [OpenAlex.Person]
            do { found = try await openAlex.searchPeople(q) } catch {
                guard seq == whoSeq else { return }
                results = []
                status("Search is unavailable right now. You can still add keywords yourself below.", error: true)
                return
            }
            guard seq == whoSeq else { return }
            status(found.isEmpty ? "Nobody found yet. Keep typing, or add keywords yourself below." : "")
            showResults(OpenAlex.closest(q, found), wider: false)
            // The typing has stopped on a whole-looking word: look deeper once. (A
            // single word waits a little longer: it may be the start of two.)
            let words = Scoring.plain(q).split(separator: " ").map(String.init)
            guard let last = words.last, last.utf16.count >= 3 else { return }
            try? await Task.sleep(nanoseconds: words.count < 2 ? 900_000_000 : 600_000_000)
            guard !Task.isCancelled, seq == whoSeq else { return }
            all = found
            allQuery = q
            allSeq = seq
            let hci = (try? await searchDeep(q, hci: true)) ?? []
            guard seq == whoSeq else { return }
            all = OpenAlex.merged(all, hci)
            // Somebody in HCI has this name: list them first and leave the rest
            // to the last row. Nobody: look among everyone straight away.
            if !hci.contains(where: { OpenAlex.fits(words, Scoring.plain($0.name).split(separator: " ").map(String.init)) }) {
                await everyone()
                return
            }
            showAll(wider: true)
        }
    }

    private func showAll(wider: Bool) {
        if !all.isEmpty { status(""); showResults(OpenAlex.closest(allQuery, all), wider: wider) }
    }

    private func everyone() async {
        let seq = allSeq, q = allQuery
        do {
            let more = try await searchDeep(q, hci: false)
            guard seq == whoSeq else { return }
            all = OpenAlex.merged(all, more)
            showAll(wider: false)
        } catch {
            if seq == whoSeq { showAll(wider: false) }   // out of allowance or offline: keep what is shown
        }
    }

    /// The list's last row: "Not listed? Search every field for this name".
    func searchEveryField() {
        widerBusy = true
        Task { await everyone() }
    }

    /// Typing in the ORCID box: the lookup starts by itself as soon as a whole
    /// iD has been typed or pasted (also a full orcid.org link).
    func typeOrcid(_ text: String) {
        orcidQuery = text
        orcidSay("")
        if OpenAlex.orcid(in: text) == nil { orcidDone = "" }
        lookupOrcid(complain: false)
    }

    @ObservationIgnored private var orcidDone = ""

    /// Return in the ORCID box (`complain`: say so if it is not an iD).
    func lookupOrcid(complain: Bool) {
        guard let id = OpenAlex.orcid(in: orcidQuery) else {
            if complain { orcidSay("That is not an ORCID iD. It is 16 digits, like 0000-0002-1825-0097.", error: true) }
            return
        }
        if id == orcidDone { return }          // (already looking this one up)
        orcidDone = id
        status("")
        orcidSay("Looking up " + id + "…")
        let openAlex = openAlex
        Task {
            let who = await openAlex.orcidPerson(id)
            pick(PickedAuthor(key: "orcid:" + id, name: who.name, sub: who.sub), orcid: true)
        }
    }

    /// A name in the list was tapped.
    func pick(_ a: OpenAlex.Person) {
        pick(PickedAuthor(key: a.key, name: a.name, sub: [a.aff, a.sub].filter { !$0.isEmpty }.joined(separator: " · ")),
             orcid: false)
    }

    @ObservationIgnored private var pickTask: Task<Void, Never>?

    /// Read the person's papers, make their paper profile and keywords, store
    /// them and match. `orcid`: progress is reported under the ORCID box.
    func pick(_ author: PickedAuthor, orcid: Bool) {
        let say: (String, Bool) -> Void = orcid ? { [weak self] in self?.orcidSay($0, error: $1) }
                                                 : { [weak self] in self?.status($0, error: $1) }
        // The list goes away and stays away: a search still on its way back
        // must not refill it.
        whoSeq += 1
        whoTimer?.cancel()
        whoTask?.cancel()
        results = []
        widerOffered = false
        whoQuery = ""
        if orcid { status("") } else { orcidSay("") }
        say("Reading " + author.name + "’s papers…", false)
        pickTask?.cancel()
        let openAlex = openAlex
        pickTask = Task {
            do {
                async let ix = index()
                async let fetched = openAlex.fetchWorks(author.key)
                let (index, all) = try await (ix, fetched)
                let works = all.filter { !$0.title.isEmpty }
                let made = await Task.detached(priority: .userInitiated) { () -> ([String], [(term: String, weight: Double)]) in
                    works.isEmpty ? ([], []) : (Scoring.generateKeywords(index, works.map(\.kws)),
                                                Scoring.paperProfile(index, works.map { ($0.title, $0.abstract) }))
                }.value
                guard !Task.isCancelled else { return }
                let (terms, vec) = made
                user.papers = vec.isEmpty ? nil : PaperVector(terms: vec.map(\.term), weights: vec.map(\.weight), n: works.count)
                profile.muted = []
                let manual = profile.keywords.filter { !$0.auto }
                let taken = Set(manual.map { Scoring.norm($0.k) })
                profile.author = author
                profile.keywords = terms.filter { !taken.contains(Scoring.norm($0)) }.map { Keyword(k: $0, auto: true) } + manual
                if !works.isEmpty { orcidQuery = "" }
                say(works.isEmpty ? "No papers found for this profile. Add keywords yourself below."
                    : "Matched the program to your \(works.count)" + (works.count == 1 ? " paper. " : " papers. ") +
                      (terms.isEmpty ? "Add keywords below to steer it."
                       : "The keywords below are what stood out: remove any that are off, or add your own."), false)
                refresh()
                // In the introduction: on to the keywords, whether or not any were made
                // (with none, that step says why and asks for some).
                if obOn && step == .you {
                    kwNote = works.isEmpty ? "No papers found for " + author.name + ". Add a few keywords yourself." : ""
                    if !kwNote.isEmpty { refresh() }
                    go(.keywords)
                }
            } catch {
                guard !Task.isCancelled else { return }
                say("Could not read that profile right now. You can still add keywords yourself below.", true)
            }
        }
    }

    /// Someone found by name before scores were made from their papers has
    /// keywords but no profile of their papers yet: read the papers once more,
    /// quietly. Their keywords are left as they are.
    private func rereadPapers() {
        guard let key = profile.author?.key, !key.isEmpty, vec == nil else { return }
        let openAlex = openAlex
        Task {
            guard let fetched = try? await openAlex.fetchWorks(key), let index = try? await index() else { return }
            let works = fetched.filter { !$0.title.isEmpty }
            let made = await Task.detached(priority: .utility) {
                works.isEmpty ? [] : Scoring.paperProfile(index, works.map { ($0.title, $0.abstract) })
            }.value
            if made.isEmpty || vec != nil { return }
            user.papers = PaperVector(terms: made.map(\.term), weights: made.map(\.weight), n: works.count)
            refresh()
        }
    }

    // MARK: The introduction's steps

    /// The one button at the foot: what it says.
    var obLabel: (text: String, skip: Bool) {
        let skip = (step == .you && profile.author == nil) || (step == .keywords && profile.keywords.isEmpty)
        switch step {
        case .intro: return ("Get started", false)
        case .you: return (skip ? "Skip this step" : "Continue", skip)
        case .keywords: return (skip ? "Skip for now" : "Show my program", skip)
        }
    }

    func go(_ s: Step) { step = s }

    /// The one button at the foot was pressed; true when the introduction is over.
    func next() -> Bool {
        switch step {
        case .intro: go(.you)
        case .you: go(.keywords)
        case .keywords: finish(); return true
        }
        return false
    }

    func back() { go(step == .you ? .intro : .you) }

    /// Finished or skipped: from now on the profile is stored even if it is blank.
    func finish() {
        introDone = true
        save()
    }
}
