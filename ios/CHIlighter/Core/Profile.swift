import Foundation

// What the app knows about its user: who they said they are and the keywords
// their scores are made from. The same shapes the website keeps in the
// browser (chi27.profile and chi27.papers, see the settings script in
// apps/chi27.py). Kept on the device by UserStore; never sent anywhere.

/// One keyword. `auto`: made from the person's papers rather than typed.
/// A keyword picked from the topic list also has `topic` (its id) and `terms`
/// (everything it looks for).
struct Keyword: Codable, Hashable {
    var k: String
    var auto: Bool
    var topic: String?
    var terms: [String]?
}

/// The person picked from OpenAlex: `key` is what their works are fetched by.
struct PickedAuthor: Codable, Hashable {
    var key: String
    var name: String
    var sub: String
}

struct Profile: Codable, Equatable {
    var author: PickedAuthor?
    var keywords: [Keyword] = []
    /// Keywords made from their papers that they removed ("that is not me"), normalised.
    var muted: [String]?

    var isBlank: Bool { author == nil && keywords.isEmpty }
}

/// The person's own papers as one list of weighted terms, heaviest first
/// (chi27.papers: {v: [[term, weight], ...], n: number of papers}).
struct PaperVector: Codable, Equatable {
    var terms: [String]
    var weights: [Double]
    /// How many papers it was made from.
    var n: Int

    var isEmpty: Bool { terms.isEmpty }
}
