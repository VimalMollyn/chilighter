import SwiftUI

/// Search across papers, people, affiliations and sessions: a box, a status
/// line and the results, which follow every keystroke (the website's Search page).
struct SearchView: View {
    @Environment(Program.self) private var program
    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router

    @State private var query = SearchView.launchQuery()
    @State private var results = SearchResults.empty("")
    @State private var core: SearchCore?
    @State private var people: SearchPeople?
    @State private var searching: Task<Void, Never>?
    @FocusState private var typing: Bool

    /// `-query` fills the box the first time Search opens, not every time.
    @MainActor private static var launchQueryUsed = false
    @MainActor private static func launchQuery() -> String {
        defer { launchQueryUsed = true }
        return launchQueryUsed ? "" : DebugLaunch.query
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                box
                let status = core == nil ? "Loading the program…" : results.status
                if !status.isEmpty {
                    Text(status)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.faint)
                        .lineSpacing(1.5)
                        .padding(.top, 8)
                        .padding(.horizontal, 2)
                }
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(results.groups) { group in
                        SearchHeading(text: group.heading)
                        ForEach(group.rows) { row in
                            SearchRowView(row: row) { router.open(row.route) }
                        }
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .padding(.horizontal, Theme.pageMargin)
            .padding(.top, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageChrome(title: "Search", search: false)
        .onAppear { typing = true }
        .onChange(of: query) { run() }
        .task {
            core = await SearchCorpusCache.shared.core(program)
            run()
            // People and affiliations come with the details: search what there
            // is now, and again once they are here.
            if let details = await program.loadedDetails() {
                people = await SearchCorpusCache.shared.people(details)
                run()
            }
        }
    }

    private var box: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.faint)
                .frame(width: 18, height: 18)
            TextField("Papers, people, affiliations, sessions", text: $query)
                .font(.system(size: 16))
                .foregroundStyle(Theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { typing = false }
                .focused($typing)
                .accessibilityLabel("Search the whole program")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.fainter)
                }
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background { CardShape(radius: Theme.cardRadius) }
    }

    /// Search off the main thread; a result that comes back for text no longer
    /// in the box is dropped.
    private func run() {
        guard let core else { return }
        let q = query, people = people, scores = user.scores
        searching?.cancel()
        searching = Task {
            let found = await Task.detached(priority: .userInitiated) {
                SearchEngine.run(q, core: core, people: people, scores: scores)
            }.value
            if !Task.isCancelled, q == query { results = found }
        }
    }
}

/// A group's heading: "PAPERS (FIRST 40)".
struct SearchHeading: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .kerning(0.48)
            .foregroundStyle(Theme.faint)
            .padding(.top, 10)
            .padding(.bottom, 2)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One result: a paper's score dot, its title (with a star in front if it is
/// starred), the authors, and where it is, with any award in front.
struct SearchRowView: View {
    let row: SearchRow
    let open: () -> Void
    @Environment(UserStore.self) private var user

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                if let dot = row.dot {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(Self.dotColor(user.tier(score: dot)))
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineSpacing(1.5)
                    if let sub = row.sub {
                        Text(sub)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .lineSpacing(1.5)
                            .padding(.top, 2)
                    }
                    if !row.place.isEmpty || row.award != nil {
                        SearchPlace(text: row.place, award: row.award).padding(.top, 3)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SearchRowPress())
        .accessibilityElement(children: .combine)
    }

    private var title: Text {
        let starred = row.starKey.map { user.isStarred($0) } ?? false
        guard starred else { return Text(row.title) }
        return Text("\(Text("★").font(.system(size: 13)).foregroundColor(Theme.star))\u{2009}\(Text(row.title))")
    }

    /// The dot's colours: as the cards', except a paper nothing matched, which is a shade darker (#e5e5e7).
    static func dotColor(_ tier: Tier) -> Color { tier == .low ? Theme.field : tier.color }
}

/// The blue line under a result: "Thu 09:00 · Session name", after the award if it has one.
struct SearchPlace: View {
    let text: String
    let award: Award?

    var body: some View {
        Group {
            if let award {
                let ink = award == .best ? Theme.goldText : Theme.secondary
                let icon = Text(Image(systemName: award == .best ? "trophy.fill" : "rosette"))
                    .foregroundColor(award == .best ? Theme.gold : Theme.silver)
                Text("\(icon) \(Text(award.label + " · ").foregroundColor(ink))\(text)")
            } else {
                Text(text)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Theme.blue)
    }
}

/// A white row with the site's corner and shadow, a shade darker while pressed.
struct SearchRowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background { CardShape(radius: 10, fill: configuration.isPressed ? Color(hex: 0xfafafa) : Theme.card) }
    }
}

/// A card's white shape with the site's faint shadow. (The shadow is on the
/// shape alone: put on the whole view, as `.card()` does, every line of text
/// and every chip inside casts one too.)
struct CardShape: View {
    var radius: CGFloat
    var fill: Color = Theme.card
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(fill)
            .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
    }
}
