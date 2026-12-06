import SwiftUI

/// One person: their affiliations and everything they have in the program.
struct AuthorView: View {
    let authorID: Int

    var body: some View {
        DetailsGate(kind: "Author", find: { $0.author(authorID) }) { author, _ in
            AuthorPage(author: author)
        }
    }
}

private struct AuthorPage: View {
    let author: Author
    @Environment(Program.self) private var program
    @Environment(Router.self) private var router

    var body: some View {
        let items = program.items(author.items)
        ScrollView {
            VStack(spacing: 0) {
                PersonHead(name: author.name, count: "\(papersText(items.count)) at \(program.conference)",
                           starText: "Star all of this author's papers", starKey: author.starKey,
                           members: author.items) {
                    if !author.insts.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(author.insts, id: \.self) { inst in
                                Button { router.open(.affiliation(inst)) } label: {
                                    Text(inst)
                                        .font(.system(size: 15))
                                        .foregroundStyle(Theme.blue)
                                        .multilineTextAlignment(.leading)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 4)
                    }
                }
                LazyVStack(spacing: Theme.cardGap) {
                    ForEach(items) { item in PaperCard(item: item, showsSession: true) }
                }
            }
            .padding(.horizontal, Theme.pageMargin)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .pageChrome()
        .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
    }
}
