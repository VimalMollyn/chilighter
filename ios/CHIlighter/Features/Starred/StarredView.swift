import SwiftUI

/// Everything starred, day by day in program order (the website's Starred page).
///
/// The list is made when the screen comes into view. Unstarring a paper here
/// leaves its card where it is, its star now an outline, so that it can be
/// starred again; it is gone the next time the screen is opened, as on the
/// website (where the page is only built when it loads).
struct StarredView: View {
    @Environment(Program.self) private var program
    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router
    @State private var listing: StarredListing?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let listing {
                    Text(listing.status)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.faint)
                        .lineSpacing(1.5)
                        .padding(.top, 8)
                        .padding(.horizontal, 2)
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(listing.groups.enumerated()), id: \.element.session.id) { n, group in
                            let day = group.session.start.weekday
                            if n == 0 || listing.groups[n - 1].session.start.weekday != day {
                                SearchHeading(text: CalendarDay.weekdayLong(group.session.day))
                            }
                            if group.own { sessionRow(group.session) }
                            ForEach(group.papers) { item in
                                StarredCard(item: item, when: "\(item.start.map { "\(day) \($0.hhmm)" } ?? group.session.start.dayAndTime) · \(group.session.name)")
                            }
                        }
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 24)
                }
            }
            .padding(.horizontal, Theme.pageMargin)
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .pageChrome(title: "Starred")
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(current: .starred) }
        .onAppear { listing = StarredListing(program: program, starred: user.starred) }
    }

    /// A starred session that lists nothing: its name and when and where it is.
    private func sessionRow(_ s: Session) -> some View {
        let row = SearchRow(id: s.id, route: .session(s.id), starKey: s.id, title: AttributedString(s.name), sub: nil,
                            place: [s.start.dayAndTime, s.kind, s.room].filter { !$0.isEmpty }.joined(separator: " · "),
                            dot: nil, award: nil)
        return SearchRowView(row: row) { router.open(row.route) }
    }
}

/// A starred paper's card, as the website's Starred page draws it: the score
/// bar with the star, then when and where, the award, the title and the
/// authors (six at most). Unlike `PaperCard` it has no first-page picture,
/// and its award is named with its symbol.
struct StarredCard: View {
    let item: Item
    /// "Thu 09:00 · Session name"
    let when: String

    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router

    var body: some View {
        let tier = user.tier(item.id)
        HStack(alignment: .top, spacing: 0) {
            ScoreBar(score: user.hasScores ? user.scoreText(item.id) : nil, tier: tier, starred: user.isStarred(item.id)) {
                user.toggleStar(item.id)
            }
            Button { router.open(.item(item.id)) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    meta
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .lineSpacing(1.5)
                        .padding(.top, 3)
                    if !item.authors.isEmpty {
                        Text(item.authorLine)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondary)
                            .lineSpacing(1.5)
                            .padding(.top, 4)
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardPress())
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { if let award = item.award { AwardRim(award: award, seed: item.id) } }
        // (one shadow for the card as a whole, not one for each line of text on it)
        .compositingGroup()
        .shadow(color: item.award.map { AwardRim.glow($0) } ?? .black.opacity(0.05),
                radius: item.award == nil ? 1 : 6, x: 0, y: item.award == nil ? 1 : 0)
        .accessibilityElement(children: .contain)
    }

    /// When and where, and the award after it (under it where the line is full).
    private var meta: some View {
        FlowRow(spacing: 8, lineSpacing: 2) {
            Text(when).foregroundStyle(Theme.blue).monospacedDigit()
            if let award = item.award {
                HStack(spacing: 3) {
                    AwardIcon(award: award, size: 11)
                    Text(award.label)
                }
                .foregroundStyle(award == .best ? Theme.goldText : Theme.secondary)
                .fixedSize()
            }
        }
        .font(.system(size: 11, weight: .semibold))
    }
}
