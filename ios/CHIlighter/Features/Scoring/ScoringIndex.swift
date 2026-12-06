import Foundation
import os

/// The program's text as the scoring functions read it (the website's
/// /chi27/index.json after its loadIndex), with what they derive from it made
/// once: the papers each word is in (`ix.at` on the site) and each paper's
/// title and abstract as the words that count (`ix.words`).
///
/// Several megabytes: Settings keeps one while it is open and lets it go
/// afterwards. Immutable once made, so it is read from any thread.
final class ScoringIndex: Sendable {
    let ids: [Int]
    /// " title " for each paper, padded with a space at each end (as the site pads it)
    let t: [[UInt8]]
    /// " abstract "
    let a: [[UInt8]]
    /// strong fields (each author, each affiliation), each " padded "
    let m: [[[UInt8]]]
    /// weak fields (the session's name, the kind of content, the award)
    let x: [[[UInt8]]]

    /// Every word of the program, numbered.
    let vocab: [String: Int32]
    /// word number -> the papers it is in anywhere (title, abstract, a name, the session...), in order
    let at: [[Int32]]
    /// For each paper, the numbers of the words of its title and abstract that can count (wordsOf).
    let titleWords: [[Int32]]
    let abstractWords: [[Int32]]

    var count: Int { ids.count }

    /// Read the program's index (in the background) and prepare it.
    @MainActor
    static func load(_ program: Program) async throws -> ScoringIndex {
        let started = CFAbsoluteTimeGetCurrent()
        let raw = try await program.loadIndex()
        let ix = await Task.detached(priority: .userInitiated) { ScoringIndex(raw) }.value
        let ms = (CFAbsoluteTimeGetCurrent() - started) * 1000
        Logger(subsystem: "com.chilighter.app", category: "scoring")
            .info("index read and prepared in \(ms, format: .fixed(precision: 1)) ms")
        return ix
    }

    init(_ raw: RawIndex) {
        let n = raw.ids.count
        func padded(_ s: String) -> [UInt8] {
            var b: [UInt8] = [0x20]
            b.reserveCapacity(s.utf8.count + 2)
            b.append(contentsOf: s.utf8)
            b.append(0x20)
            return b
        }
        // (x ? x.split('|') : []: an empty field list has no fields at all)
        func fields(_ list: [String], _ i: Int) -> [[UInt8]] {
            guard i < list.count, !list[i].isEmpty else { return [] }
            return list[i].split(separator: "|", omittingEmptySubsequences: false).map { padded(String($0)) }
        }
        ids = raw.ids
        t = raw.t.map(padded)
        a = raw.a.map(padded)
        m = (0..<n).map { fields(raw.m, $0) }
        x = (0..<n).map { fields(raw.x, $0) }

        var vocab: [String: Int32] = [:]
        var keeps: [Bool] = []
        var at: [[Int32]] = []
        var titleWords: [[Int32]] = []
        var abstractWords: [[Int32]] = []
        titleWords.reserveCapacity(n)
        abstractWords.reserveCapacity(n)

        func number(_ word: Substring) -> Int32 {
            let w = String(word)
            if let id = vocab[w] { return id }
            let id = Int32(keeps.count)
            vocab[w] = id
            keeps.append(Scoring.counts(w))
            at.append([])
            return id
        }
        func words(_ s: String) -> [Int32] {
            s.split(separator: " ").map(number)
        }

        for i in 0..<n {
            let tw = words(raw.t[i])
            let aw = words(raw.a[i])
            var seen = Set<Int32>(tw)
            seen.formUnion(aw)
            for list in [raw.m, raw.x] where i < list.count {
                for f in list[i].split(separator: "|") { seen.formUnion(words(String(f))) }
            }
            // (papers are visited in order, so each word's list is in program order)
            for w in seen { at[Int(w)].append(Int32(i)) }
            titleWords.append(tw.filter { keeps[Int($0)] })
            abstractWords.append(aw.filter { keeps[Int($0)] })
        }
        self.at = at
        self.vocab = vocab
        self.titleWords = titleWords
        self.abstractWords = abstractWords
    }
}
