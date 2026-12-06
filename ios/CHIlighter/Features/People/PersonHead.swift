import SwiftUI

/// The top of an author's or an affiliation's page: the name, large, what it
/// has at the conference, and a star for all of its papers (the website's
/// .person-head).
struct PersonHead<Middle: View>: View {
    let name: String
    let count: String
    let starText: String
    let starKey: String
    let members: [Int]
    @ViewBuilder var middle: Middle

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(name)
                    .font(.system(size: 26, weight: .bold))
                    .kerning(-0.52)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                middle
                Text(count)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faint)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GroupStarButton(label: "All papers", accessibilityText: starText, key: starKey, members: members)
        }
        .padding(.init(top: 6, leading: 6, bottom: 14, trailing: 6))
    }
}

/// What a page about a person or an institution shows: nothing while the
/// program's details are still being read, "No such …" once they are there
/// and it is not in them.
struct DetailsGate<Found, Content: View>: View {
    let kind: String
    let find: (ProgramDetails) -> Found?
    @ViewBuilder let content: (Found, ProgramDetails) -> Content

    @Environment(Program.self) private var program

    var body: some View {
        if let details = program.details {
            if let found = find(details) {
                content(found, details)
            } else {
                ScrollView {
                    PageNote(text: "No such \(kind.lowercased()).").padding(.horizontal, Theme.pageMargin).padding(.top, 12)
                }
                .pageChrome(title: kind)
            }
        } else {
            Theme.page.ignoresSafeArea()
                .pageChrome()
                .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
        }
    }
}

/// "17 papers", "1 paper"
func papersText(_ n: Int) -> String { "\(n) paper\(n == 1 ? "" : "s")" }
