import SwiftUI

/// One day (the site's day page): its sessions under a small time heading for
/// each time slot, a Now line on today's page, and the page filter.
/// `anchor`: where it opens scrolled to (the Now line, or a time from a tap on
/// the week's timetable).
struct DayView: View {
    let date: String
    var anchor: DayAnchor? = nil
    @Environment(Program.self) private var program
    @Environment(SimClock.self) private var clock
    @State private var filter = DebugLaunch.query
    @State private var anchored = false

    private static let nowID = "day-now"

    /// What the list shows, top to bottom.
    private enum Entry: Identifiable {
        case now
        case heading(DayGroup)
        case row(DayRow, first: Bool)

        var id: String {
            switch self {
            case .now: DayView.nowID
            case .heading(let g): "t" + g.start.hhmm
            case .row(let r, _): r.id
            }
        }
    }

    var body: some View {
        let groups = DayRows.of(date, in: program)
        let words = DayRows.words(filter)
        let visible = groups.map { g in words.isEmpty ? g.rows : g.rows.filter { DayRows.matches($0.text, words) } }
        let nowGroup = nowGroupIndex(groups)
        let entries = Self.entries(groups, visible: visible, nowGroup: nowGroup)
        let nothing = !words.isEmpty && !groups.isEmpty && visible.allSatisfy(\.isEmpty)

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { i, entry in
                        view(entry, after: i > 0 ? entries[i - 1] : nil)
                    }
                    if nothing { EmptyNote(text: PageFilter.nothing(filter)) }
                }
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .pageChrome(title: CalendarDay.weekdayLong(date), subtitle: CalendarDay.monthDay(date))
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomBar(filter: $filter,
                          onNow: date == program.nowDay(today: clock.today)
                            ? { scrollToNow(proxy, groups: groups, visible: visible, animated: true) } : nil)
            }
            .task {
                guard !anchored else { return }
                anchored = true
                // (once the list has been laid out: a lazy list cannot be scrolled before)
                await Task.yield()
                switch anchor {
                case .now: scrollToNow(proxy, groups: groups, visible: visible, animated: false)
                case .time(let t): scrollTo(t, proxy, groups: groups, visible: visible)
                case nil: break
                }
            }
        }
    }

    // MARK: Now

    /// On today's page, the Now line goes above the first time slot that still
    /// has a session running or to come; everything over is above it.
    private func nowGroupIndex(_ groups: [DayGroup]) -> Int? {
        guard clock.today == date else { return nil }
        let now = clock.now
        return groups.firstIndex { $0.end > now }
    }

    /// To the Now line; with none, to the first session shown that has not
    /// finished (or the last one).
    private func scrollToNow(_ proxy: ScrollViewProxy, groups: [DayGroup], visible: [[DayRow]], animated: Bool) {
        let target: String
        if nowGroupIndex(groups) != nil {
            target = Self.nowID
        } else {
            let now = clock.now
            let shown = zip(groups, visible).flatMap { g, rows in rows.map { (g, $0) } }
            guard let (g, row) = shown.first(where: { $0.1.end >= now }) ?? shown.last else { return }
            // a row that starts its time slot is shown with its heading
            target = visible[groups.firstIndex { $0.id == g.id } ?? 0].first?.id == row.id ? "t" + g.start.hhmm : row.id
        }
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(target, anchor: .top) }
        } else {
            proxy.scrollTo(target, anchor: .top)
        }
    }

    /// To the time slot that starts at `time` ("09:00"), or the first one after it.
    private func scrollTo(_ time: String, _ proxy: ScrollViewProxy, groups: [DayGroup], visible: [[DayRow]]) {
        let shown = zip(groups, visible).filter { !$0.1.isEmpty }.map(\.0)
        guard let g = shown.first(where: { $0.start.hhmm == time }) ?? shown.first(where: { $0.start.hhmm >= time })
        else { return }
        proxy.scrollTo("t" + g.start.hhmm, anchor: .top)
    }

    // MARK: Layout

    /// Groups the filter leaves empty are hidden. The Now line keeps its place
    /// whatever the filter hides, as on the site.
    private static func entries(_ groups: [DayGroup], visible: [[DayRow]], nowGroup: Int?) -> [Entry] {
        var out: [Entry] = []
        for (i, g) in groups.enumerated() {
            if i == nowGroup { out.append(.now) }
            guard !visible[i].isEmpty else { continue }
            out.append(.heading(g))
            for (k, row) in visible[i].enumerated() { out.append(.row(row, first: k == 0)) }
        }
        return out
    }

    /// The site's spacing: 12 points between time slots (and around the Now
    /// line, which is pulled 2 points closer on each side), 4 between rows,
    /// and the heading's own 2-point margin above and 1 below.
    @ViewBuilder private func view(_ entry: Entry, after previous: Entry?) -> some View {
        switch entry {
        case .now:
            NowLine()
                .padding(.top, previous == nil ? -2 : 10)
                .padding(.bottom, -2)
        case .heading(let g):
            TimeHeading(text: g.start.ampm)
                .padding(.top, (previous == nil ? 0 : 12) + 2)
                .padding(.horizontal, 4)
        case .row(let row, let first):
            DaySessionRow(row: row)
                .padding(.top, first ? 1 + 4 : 4)
        }
    }
}

/// "9:00 AM", with a hairline beside it, where a new time slot begins.
private struct TimeHeading: View {
    let text: String
    var body: some View {
        HStack(spacing: 8) {
            Text(text)
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Theme.text)
            Theme.rule.frame(height: 1)
        }
        .accessibilityAddTraits(.isHeader)
    }
}
