import SwiftUI

/// One session: its name, time and room on a row that stays put under the top
/// bar, with a star for the whole session, then its papers, one card each.
/// While the session is on, a Now line sits above the talk that is on or next.
struct SessionView: View {
    let sessionID: String
    @Environment(Program.self) private var program
    @State private var filter = DebugLaunch.query

    var body: some View {
        if let session = program.session(sessionID) {
            SessionPage(session: session, filter: $filter)
        } else {
            ScrollView {
                PageNote(text: "No such session.").padding(.horizontal, Theme.pageMargin).padding(.top, 12)
            }
            .pageChrome(title: "Session")
        }
    }
}

private struct SessionPage: View {
    let session: Session
    @Binding var filter: String

    @Environment(Program.self) private var program
    @Environment(UserStore.self) private var user
    @Environment(SimClock.self) private var clock

    private enum Row: Identifiable {
        case now
        case card(Int, SessionEntry, Item)
        var id: String {
            switch self {
            case .now: "now"
            case let .card(i, _, _): "c\(i)"
            }
        }
    }

    var body: some View {
        let pairs = program.entries(of: session)
        let now = clock.now
        // The talk that is on, or next up, while the session runs (none for
        // items without times of their own, such as posters).
        let isOn = session.start <= now && now < session.end
        let current = isOn ? pairs.firstIndex { $0.entry.end.map { $0 > now } ?? false } : nil
        let match = PageFilter(filter)
        var rows: [Row] = []
        var shown = 0
        for (i, pair) in pairs.enumerated() {
            if i == current { rows.append(.now) }
            if match.matches(cardText(pair.entry, pair.item)) {
                rows.append(.card(i, pair.entry, pair.item))
                shown += 1
            }
        }

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Theme.cardGap) {
                    ForEach(rows) { row in
                        switch row {
                        case .now: NowLine().padding(.vertical, -2).id("now")
                        case let .card(_, entry, item): PaperCard(item: item, entry: entry)
                        }
                    }
                    if pairs.isEmpty {
                        PageNote(text: "Nothing is listed for this session.")
                    } else if !match.isEmpty && shown == 0 {
                        EmptyNote(text: PageFilter.nothing(filter))
                    }
                }
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 10)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .top, spacing: 0) { head }
            .pageChrome()
            // (no title in the bar, but the session's name on the next screen's back button)
            .navigationTitle(session.name)
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomBar(filter: $filter, room: session.roomId, showsNow: current != nil) {
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo("now", anchor: .top) }
                }
            }
            .task {
                // (-sessionNow 1 presses Now once the page is up, for pictures)
                guard UserDefaults.standard.bool(forKey: "sessionNow"), current != nil else { return }
                try? await Task.sleep(nanoseconds: 500_000_000)
                withAnimation { proxy.scrollTo("now", anchor: .top) }
            }
        }
    }

    /// The session's name in full, its day, time and room, and its star.
    private var head: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.name)
                    .font(.system(size: 20, weight: .bold))
                    .lineSpacing(1)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text([session.whenText, session.room].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            GroupStarButton(label: "Session", accessibilityText: "Star this session",
                            key: session.id, members: session.itemIDs)
        }
        .padding(.init(top: 12, leading: 14, bottom: 10, trailing: 14))
        .background(Theme.page.opacity(0.92))
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Theme.line.frame(height: 1) }
    }

    /// What is written on a paper's card, which the page filter looks in.
    private func cardText(_ entry: SessionEntry, _ item: Item) -> String {
        [user.hasScores ? user.scoreText(item.id) : "", entry.timeText, item.award?.label ?? "",
         item.title, item.authorLine].joined(separator: " ")
    }
}
