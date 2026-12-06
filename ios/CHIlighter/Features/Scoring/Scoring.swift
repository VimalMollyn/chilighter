import Foundation
import os

/// Scores: how close each item of the program is to the user's own work and
/// keywords. A port of the website's settings script (`_JS_SETTINGS` in
/// apps/chi27.py), function for function and with the same names, so that it
/// gives the same scores to the point: ScoringParityTests runs both on the same
/// inputs. Where JavaScript and Swift differ quietly (a Map's order, a stable
/// sort, Math.round), the comments say how the difference is kept out.
///
/// Everything here is a pure function of a `ScoringIndex` and its inputs, and
/// is meant to run off the main thread.
enum Scoring {
    private static let log = Logger(subsystem: "com.chilighter.app", category: "scoring")

    /// Make the scores again from the profile kept on the device, and store them
    /// (`user.setScores`). Called when the app comes with a new program.
    @MainActor
    static func refresh(program: Program, user: UserStore) async {
        guard let profile = user.profile else { return }
        let vec = user.papers.flatMap { $0.isEmpty ? nil : $0 }
        if profile.keywords.isEmpty && vec == nil {
            user.setScores([:], version: program.version)
            return
        }
        guard let ix = try? await ScoringIndex.load(program) else { return }
        let coloured = user.tiers[0]
        let res = await Task.detached(priority: .utility) {
            computeScores(ix, profile.keywords, vec, profile.muted, coloured: coloured)
        }.value
        user.setScores(res.scores, version: program.version)
    }

    // MARK: Text

    /// Fold plurals: devices→device, watches→watch, technologies→technology.
    /// Must stay identical to `stem` in the settings script and `_stem` in the Python file.
    static func stem(_ w: String) -> String {
        if w.utf16.count <= 3 || w.hasSuffix("ss") || w.hasSuffix("is") || w.hasSuffix("us") { return w }
        if w.utf16.count > 4 && w.hasSuffix("ies") { return String(w.dropLast(3)) + "y" }
        if w.hasSuffix("ches") || w.hasSuffix("shes") || w.hasSuffix("xes") || w.hasSuffix("zes") || w.hasSuffix("sses") {
            return String(w.dropLast(2))
        }
        return w.hasSuffix("s") ? String(w.dropLast()) : w
    }

    /// Same normalisation as the index: lower case, accents folded, anything
    /// that is not a letter or digit a space, plurals folded (`norm`; `_norm_text`).
    /// (Combining marks are dropped without breaking the word, as the site's
    /// removal before its split does; the rest is ASCII, so code units and
    /// scalars cannot disagree.)
    static func norm(_ text: String) -> String {
        var words: [String] = []
        var cur: [UInt8] = []
        func flush() {
            guard !cur.isEmpty else { return }
            words.append(stem(String(decoding: cur, as: UTF8.self)))
            cur.removeAll(keepingCapacity: true)
        }
        for s in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            let v = s.value
            if v >= 0x300 && v <= 0x36f { continue }
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) { cur.append(UInt8(v)) } else { flush() }
        }
        flush()
        return words.joined(separator: " ")
    }

    /// The same without folding plurals (`plain`, used to compare names).
    static func plain(_ text: String) -> String {
        var out: [UInt8] = []
        var gap = false
        for s in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            let v = s.value
            if v >= 0x300 && v <= 0x36f { continue }
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) {
                if gap && !out.isEmpty { out.append(0x20) }
                gap = false
                out.append(UInt8(v))
            } else {
                gap = true
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// JavaScript's String.prototype.trim.
    static func jsTrim(_ s: String) -> String {
        s.trimmingCharacters(in: jsSpace)
    }
    private static let jsSpace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))

    /// JavaScript's Math.round: halves go up. (Swift's .rounded() takes them away
    /// from zero, which differs below zero.)
    static func jsRound(_ x: Double) -> Double {
        let f = x.rounded(.down)
        return x - f >= 0.5 ? f + 1 : f
    }

    /// Array.prototype.sort with a comparator: stable, so equals keep their order.
    static func stableSorted<T>(_ list: [T], by before: (T, T) -> Bool) -> [T] {
        list.enumerated().sorted { x, y in
            if before(x.element, y.element) { return true }
            if before(y.element, x.element) { return false }
            return x.offset < y.offset
        }.map(\.element)
    }

    // MARK: Matching a keyword

    /// A normalised keyword ready to look for: " term " and each of its words, " word ".
    struct Needle {
        let term: String
        let whole: [UInt8]
        let words: [[UInt8]]
        init(_ term: String) {
            self.term = term
            whole = [0x20] + Array(term.utf8) + [0x20]
            words = term.split(separator: " ", omittingEmptySubsequences: false).map { [0x20] + Array($0.utf8) + [0x20] }
        }
    }

    private static func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        hay.withUnsafeBytes { h in
            needle.withUnsafeBytes { n in memmem(h.baseAddress, h.count, n.baseAddress, n.count) != nil }
        }
    }

    // A keyword can be a topic, a person, an institution, a session, a kind of
    // content or an award. How a (normalised) keyword matches paper i:
    //   2 = in the title, or in the name of one of its authors or affiliations
    //   1 = the exact phrase in the abstract, or in its session's name, its type
    //       ("workshop", "poster") or its award ("best paper")
    //   0 = no
    // Within a title or one name the words may come in any order; words are
    // never combined across two names.
    static func inField(_ field: [UInt8], _ term: Needle) -> Bool {
        contains(field, term.whole) || (term.words.count > 1 && term.words.allSatisfy { contains(field, $0) })
    }

    static func hit(_ ix: ScoringIndex, _ i: Int, _ term: Needle) -> Int {
        if inField(ix.t[i], term) || ix.m[i].contains(where: { inField($0, term) }) { return 2 }
        return contains(ix.a[i], term.whole) || ix.x[i].contains(where: { inField($0, term) }) ? 1 : 0
    }

    /// A topic's term: not looked for among authors and affiliations; 2 = in the
    /// title, 1 = in the session's name, or the exact phrase in the abstract
    /// (not for an everyday word, `narrow`).
    static func hitTopic(_ ix: ScoringIndex, _ i: Int, _ term: Needle, _ narrow: Bool) -> Int {
        if inField(ix.t[i], term) { return 2 }
        if ix.x[i].contains(where: { inField($0, term) }) { return 1 }
        return !narrow && contains(ix.a[i], term.whole) ? 1 : 0
    }

    /// The papers a keyword could be in: those that have each of its words
    /// somewhere. Only the list of its rarest word is gone through.
    static func papersWith(_ ix: ScoringIndex, _ term: String) -> [Int32] {
        var best: [Int32]?
        for w in term.split(separator: " ", omittingEmptySubsequences: false) {
            guard let id = ix.vocab[String(w)] else { return [] }
            let list = ix.at[Int(id)]
            if best == nil || list.count < best!.count { best = list }
        }
        return best ?? []
    }

    static func dfOf(_ ix: ScoringIndex, _ term: String) -> Int {
        let needle = Needle(term)
        return papersWith(ix, term).reduce(0) { $0 + (hit(ix, Int($1), needle) > 0 ? 1 : 0) }
    }

    // MARK: Matching on the text of the person's own papers

    // A paper in the program is close to someone's work if its title and
    // abstract share words, and pairs of words in a row, with the titles and
    // abstracts of the papers that person has written: the rarer a word or
    // pair is in the program, the more it counts.
    private static let generic: Set<String> = Set((
        "a an the of and or in on for to with from by at as is are be been this that we our their its it " +
        "into via can how what which these those than more also such not but they have has were was while when who may both " +
        "will would could should there here then them you your his her").split(separator: " ").map(String.init))

    /// Whether a word can count (the test inside wordsOf).
    static func counts(_ t: String) -> Bool {
        t.utf16.count > 1 && !generic.contains(t) && !t.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    /// The words of a text that can count.
    static func wordsOf(_ text: String) -> [String] {
        text.split(separator: " ").map(String.init).filter(counts)
    }

    /// How often each word and pair occurs in one paper; its title counts three
    /// times. In the order first met, as the site's Map keeps them: that order
    /// decides ties and the order sums are made in, further on.
    static func termsOf(_ title: String, _ abstract: String) -> InsertionOrdered<Int> {
        var count = InsertionOrdered<Int>()
        for (words, weight) in [(wordsOf(title), 3), (wordsOf(abstract), 1)] {
            for j in 0..<words.count {
                count[words[j]] = (count[words[j]] ?? 0) + weight
                if j + 1 < words.count {
                    let pair = words[j] + " " + words[j + 1]
                    count[pair] = (count[pair] ?? 0) + weight
                }
            }
        }
        return count
    }

    /// Where the wanted words and pairs occur in the program, and how often, and
    /// how long each paper is (`lookUp`). `post[k]`: for wanted term k, its
    /// papers and counts; `order`: the terms in the order first found, which is
    /// the order the site's Map would go through them.
    struct Found {
        var order: [Int] = []
        var papers: [[Int32]]
        var counts: [[Int32]]
        var len: [Double]
        func df(_ k: Int) -> Int { papers[k].count }
    }

    static func lookUp(_ ix: ScoringIndex, _ wanted: [String]) -> Found {
        let n = ix.count
        var found = Found(papers: Array(repeating: [], count: wanted.count),
                          counts: Array(repeating: [], count: wanted.count),
                          len: Array(repeating: 0, count: n))
        // Each wanted term as a number: a word's, or a pair's two. A term with a
        // word the program does not have is in no paper.
        let single: UInt64 = 0xFFFF_FFFF
        var key: [UInt64: Int32] = [:]
        var first = [UInt8](repeating: 0, count: ix.vocab.count)    // 1: starts a wanted word, 2: a wanted pair
        for (k, term) in wanted.enumerated() {
            let parts = term.split(separator: " ", omittingEmptySubsequences: false)
            guard parts.count <= 2, let a = ix.vocab[String(parts[0])] else { continue }
            if parts.count == 1 {
                key[UInt64(UInt32(a)) << 32 | single] = Int32(k)
                first[Int(a)] |= 1
            } else if let b = ix.vocab[String(parts[1])] {
                key[UInt64(UInt32(a)) << 32 | UInt64(UInt32(b))] = Int32(k)
                first[Int(a)] |= 2
            }
        }
        var slot = [Int32](repeating: -1, count: wanted.count)
        var hereTerms: [Int32] = [], hereCounts: [Int32] = []
        for i in 0..<n {
            for part in 0..<2 {
                let words = part == 0 ? ix.titleWords[i] : ix.abstractWords[i]
                let weight: Int32 = part == 0 ? 3 : 1
                if !words.isEmpty { found.len[i] += Double(weight * (2 * Int32(words.count) - 1)) }
                for j in 0..<words.count {
                    let w = words[j], f = first[Int(w)]
                    if f == 0 { continue }
                    let hi = UInt64(UInt32(w)) << 32
                    if f & 1 != 0, let k = key[hi | single] {
                        if slot[Int(k)] < 0 { slot[Int(k)] = Int32(hereTerms.count); hereTerms.append(k); hereCounts.append(0) }
                        hereCounts[Int(slot[Int(k)])] += weight
                    }
                    if f & 2 != 0, j + 1 < words.count, let k = key[hi | UInt64(UInt32(words[j + 1]))] {
                        if slot[Int(k)] < 0 { slot[Int(k)] = Int32(hereTerms.count); hereTerms.append(k); hereCounts.append(0) }
                        hereCounts[Int(slot[Int(k)])] += weight
                    }
                }
            }
            for (h, k) in hereTerms.enumerated() {
                let k = Int(k)
                if found.papers[k].isEmpty { found.order.append(k) }
                found.papers[k].append(Int32(i))
                found.counts[k].append(hereCounts[h])
                slot[k] = -1
            }
            hereTerms.removeAll(keepingCapacity: true)
            hereCounts.removeAll(keepingCapacity: true)
        }
        return found
    }

    /// How much a term tells: nothing if it is in a single paper of the program
    /// (or none), or in more than a fifth of them.
    static func rarity(_ df: Int, _ n: Int) -> Double {
        Double(df) < 2 || Double(df) > Double(n) * 0.2 ? 0 : Foundation.log(Double(n) / Double(df))
    }

    static let profileTerms = 1500

    /// Someone's papers as one list of weighted terms, heaviest first: each
    /// paper weighs the same however long it is, and the papers are added up.
    /// Weights to three decimals, as the site keeps them.
    static func paperProfile(_ ix: ScoringIndex, _ works: [(title: String, abstract: String)]) -> [(term: String, weight: Double)] {
        let per = works.map { termsOf(norm($0.title), norm($0.abstract)) }
        var wanted = InsertionOrdered<Int>()
        for count in per { for term in count.keys where wanted[term] == nil { wanted[term] = wanted.keys.count } }
        let found = lookUp(ix, wanted.keys)
        let n = ix.count
        var sum = InsertionOrdered<Double>()
        for count in per {
            var v: [(String, Double)] = []
            var sq = 0.0
            for (term, c) in zip(count.keys, count.values) {
                let r = rarity(found.df(wanted[term]!), n)
                if r == 0 || r.isNaN { continue }
                let x = (1 + Foundation.log(Double(c))) * r
                v.append((term, x))
                sq += x * x
            }
            var size = sq.squareRoot()
            if size == 0 || size.isNaN { size = 1 }
            for (term, x) in v { sum[term] = (sum[term] ?? 0) + x / size }
        }
        let all = zip(sum.keys, sum.values).map { (term: $0, weight: $1) }
        return stableSorted(all) { $0.weight > $1.weight }
            .prefix(profileTerms)
            .map { (term: $0.term, weight: jsRound($0.weight * 1000) / 1000) }
            .filter { $0.weight > 0 }
    }

    /// How close each paper of the program is to such a profile (BM25: a term
    /// counts for more the rarer it is and the more often the paper uses it,
    /// with long papers not favoured for being long).
    static func profileCloseness(_ ix: ScoringIndex, _ vec: PaperVector?) -> [Double] {
        let n = ix.count
        var raw = [Double](repeating: 0, count: n)
        guard let vec, !vec.terms.isEmpty else { return raw }
        // (new Map(vec): a term listed twice keeps its first place and its last weight)
        var weight = InsertionOrdered<Double>()
        for (term, w) in zip(vec.terms, vec.weights) { weight[term] = w }
        let found = lookUp(ix, weight.keys)
        var avg = 0.0
        for i in 0..<n { avg += found.len[i] }
        avg = avg / Double(n)
        if avg == 0 || avg.isNaN { avg = 1 }
        for k in found.order {
            let x = weight.values[k] * rarity(found.df(k), n)
            if x == 0 || x.isNaN { continue }
            let papers = found.papers[k], counts = found.counts[k]
            for j in 0..<papers.count {
                let i = Int(papers[j]), c = Double(counts[j])
                raw[i] += x * c * 2.2 / (c + 1.2 * (0.25 + 0.75 * found.len[i] / avg))
            }
        }
        return raw
    }

    /// ... on the scale the colours use, 0-100: the person's tenth closest paper
    /// and anything closer is 100, the paper three tenths of the way down their
    /// list (and everything after it) is 0, in a straight line between.
    static func toScale(_ raw: [Double]) -> [Double] {
        let n = raw.count
        var out = [Double](repeating: 0, count: n)
        guard n > 0 else { return out }
        let sorted = raw.sorted(by: >)
        let top = sorted[min(n - 1, 9)], floor = sorted[min(n - 1, Int((Double(n) * 0.3).rounded(.down)))]
        guard top > floor else { return out }
        for i in 0..<n { out[i] = 100 * max(0, min(1, (raw[i] - floor) / (top - floor))) }
        return out
    }

    // MARK: Scores: the papers first, keywords on top

    static let keywordPoints = 20.0

    struct Result: Sendable {
        /// item id -> 0...100, only those of 5 and over
        var scores: [Int: Int]
        /// how many papers each keyword matches, in the keywords' order
        var counts: [Int]
        /// how many papers get a colour
        var matched: Int
        var total: Int
    }

    /// `vec` gives each paper its base score. A keyword the person added (or a
    /// topic) lifts every paper it is found in, by 20 for a weak mention and 40
    /// for a strong one; one made from their papers changes nothing while there
    /// is a paper profile (it only names what it is about) and counts like an
    /// added one without; `muted` ones lower the papers they are in. `coloured`
    /// is where yellow starts (`chi27Tiers()[0]`).
    static func computeScores(_ ix: ScoringIndex, _ keywords: [Keyword], _ vec: PaperVector?, _ muted: [String]?,
                              coloured: Int) -> Result {
        let n = ix.count
        let fromPapers = !(vec?.terms.isEmpty ?? true)
        var total = toScale(profileCloseness(ix, vec))
        var counts: [Int] = []

        // [(paper, 2 (strong) or 1 (weak))]
        func found(_ k: String, _ terms: [String]?) -> [(Int, Int)] {
            let term = norm(k)
            guard let terms else {
                guard !term.isEmpty else { return [] }
                let needle = Needle(term)
                return papersWith(ix, term).compactMap { i in
                    let h = hit(ix, Int(i), needle)
                    return h > 0 ? (Int(i), h) : nil
                }
            }
            // (a topic: a paper matches it as well as it matches the best of its terms)
            var best = [Int: Int](), order: [Int] = []
            for t in terms {
                let one = norm(t), narrow = t.hasPrefix("^")
                guard !one.isEmpty else { continue }
                let needle = Needle(one)
                for i in papersWith(ix, one) {
                    let i = Int(i), h = hitTopic(ix, i, needle, narrow)
                    if h > (best[i] ?? 0) {
                        if best[i] == nil { order.append(i) }
                        best[i] = h
                    }
                }
            }
            return order.map { ($0, best[$0]!) }
        }

        for kw in keywords {
            let at = found(kw.k, kw.terms)
            counts.append(at.count)
            if kw.auto && fromPapers { continue }
            for (i, h) in at { total[i] += keywordPoints * Double(h) }
        }
        for term in muted ?? [] {
            for (i, h) in found(term, nil) { total[i] -= keywordPoints * Double(h) }
        }
        var scores: [Int: Int] = [:]
        var matched = 0
        for i in 0..<n {
            let v = Int(jsRound(max(0, min(100, total[i]))))
            if v >= 5 { scores[ix.ids[i]] = v }       // (under half a point: as good as nothing, not kept)
            if v > 0 && v >= coloured { matched += 1 }
        }
        return Result(scores: scores, counts: counts, matched: matched, total: n)
    }

    /// computeScores, timed (the log says how long a full pass takes).
    static func timedScores(_ ix: ScoringIndex, _ keywords: [Keyword], _ vec: PaperVector?, _ muted: [String]?,
                            coloured: Int) -> Result {
        let started = CFAbsoluteTimeGetCurrent()
        let res = computeScores(ix, keywords, vec, muted, coloured: coloured)
        let ms = (CFAbsoluteTimeGetCurrent() - started) * 1000
        log.info("scored \(ix.count) papers, \(keywords.count) keywords, \(vec?.terms.count ?? 0) paper terms in \(ms, format: .fixed(precision: 1)) ms")
        return res
    }

    // MARK: Keywords for someone found by name

    static let maxKeywords = 10

    /// OpenAlex's own keywords for each of their papers: the ones that recur
    /// across the person's papers and occur in this program, rarest at CHI first.
    /// (Counted in their folded form, "soft robotic"; shown as OpenAlex writes them.)
    static func generateKeywords(_ ix: ScoringIndex, _ works: [[String]]) -> [String] {
        let n = ix.count
        var count = InsertionOrdered<Int>()
        var label: [String: String] = [:]
        for kws in works {
            var seen = Set<String>()
            for name in kws {
                let k = norm(name)
                if k.isEmpty || seen.contains(k) { continue }
                seen.insert(k)
                count[k] = (count[k] ?? 0) + 1
                if label[k] == nil { label[k] = jsTrim(name) }
            }
        }
        struct Usable { let term: String; let c: Int; let df: Int; let score: Double }
        var usable: [Usable] = []
        for (term, c) in zip(count.keys, count.values) {
            let df = dfOf(ix, term)
            if df < 1 || Double(df) > Double(n) * 0.05 { continue }     // not in the program, or too generic
            usable.append(Usable(term: term, c: c, df: df, score: Double(c) * Foundation.log(Double(n) / Double(df))))
        }
        let need = works.count >= 8 ? 2 : 1                              // must recur unless there are few papers
        var chosen = Array(stableSorted(usable.filter { $0.c >= need }) { $0.score > $1.score }.prefix(maxKeywords))
        if chosen.count < 6 {                                             // few recurring ones: add one-offs common at CHI
            chosen += stableSorted(usable.filter { $0.c < need }) { $0.df > $1.df }.prefix(6 - chosen.count)
        }
        return chosen.map { label[$0.term].flatMap { $0.isEmpty ? nil : $0 } ?? $0.term }
    }
}

/// A dictionary that remembers the order its keys were first set in, as a
/// JavaScript Map does.
struct InsertionOrdered<Value> {
    private(set) var keys: [String] = []
    private(set) var values: [Value] = []
    private var slot: [String: Int] = [:]

    subscript(key: String) -> Value? {
        get { slot[key].map { values[$0] } }
        set {
            guard let newValue else { return }
            if let i = slot[key] { values[i] = newValue } else {
                slot[key] = keys.count
                keys.append(key)
                values.append(newValue)
            }
        }
    }
}
