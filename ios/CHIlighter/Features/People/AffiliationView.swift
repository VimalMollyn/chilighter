import SwiftUI

/// One institution: its papers and its people, one or the other.
struct AffiliationView: View {
    let name: String

    var body: some View {
        DetailsGate(kind: "Affiliation", find: { $0.affiliation(name) }) { affiliation, details in
            AffiliationPage(affiliation: affiliation, details: details)
        }
    }
}

private struct AffiliationPage: View {
    let affiliation: Affiliation
    /// Worked out once, when the page is made.
    private let people: [PersonRow]

    init(affiliation: Affiliation, details: ProgramDetails) {
        self.affiliation = affiliation
        people = Self.people(affiliation, details)
    }

    @Environment(Program.self) private var program
    @Environment(Router.self) private var router
    /// (-affiliationPeople 1 opens it on its people, for pictures)
    @State private var showsPeople = UserDefaults.standard.bool(forKey: "affiliationPeople")

    private struct PersonRow: Identifiable {
        let id: Int
        let name: String
        let papers: Int
    }

    var body: some View {
        let items = program.items(affiliation.items)
        ScrollView {
            VStack(spacing: 0) {
                PersonHead(name: affiliation.name,
                           count: "\(papersText(items.count)) and \(people.count) \(people.count == 1 ? "person" : "people") at \(program.conference)",
                           starText: "Star all of this affiliation's papers", starKey: affiliation.starKey,
                           members: affiliation.items) { EmptyView() }
                switcher(papers: items.count, people: people.count).padding(.bottom, 10)
                if showsPeople {
                    LazyVStack(spacing: 6) {
                        ForEach(people) { person in row(person) }
                    }
                } else {
                    LazyVStack(spacing: Theme.cardGap) {
                        ForEach(items) { item in PaperCard(item: item, showsSession: true) }
                    }
                }
            }
            .padding(.horizontal, Theme.pageMargin)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .pageChrome()
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
    }

    /// Its people, most papers first, then by name (as the website sorts them).
    private static func people(_ affiliation: Affiliation, _ details: ProgramDetails) -> [PersonRow] {
        affiliation.people.compactMap { pair -> PersonRow? in
            guard pair.count == 2, let author = details.author(pair[0]) else { return nil }
            return PersonRow(id: author.id, name: author.name, papers: pair[1])
        }
        .sorted { a, b in
            a.papers != b.papers ? a.papers > b.papers : a.name.lowercased() < b.name.lowercased()
        }
    }

    /// "Papers 103 | People 173": the website's two-part switch.
    private func switcher(papers: Int, people: Int) -> some View {
        HStack(spacing: 2) {
            segment("Papers \(papers)", on: !showsPeople) { showsPeople = false }
            segment("People \(people)", on: showsPeople) { showsPeople = true }
        }
        .padding(2)
        .background(Theme.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func segment(_ title: String, on: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Theme.text : Theme.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.card)
                            .shadow(color: .black.opacity(0.12), radius: 1, x: 0, y: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func row(_ person: PersonRow) -> some View {
        Button { router.open(.author(person.id)) } label: {
            HStack(spacing: 10) {
                Text(person.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(papersText(person.papers)).font(.system(size: 12)).foregroundStyle(Theme.faint)
                Text("›").font(.system(size: 22)).foregroundStyle(Theme.chevron).accessibilityHidden(true)
            }
            .padding(.init(top: 8, leading: 14, bottom: 8, trailing: 10))
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPress())
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
    }
}
