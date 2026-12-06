import SwiftUI

/// The week at a glance (the site's week_page): one card per day with its
/// timetable, coloured by relevance.
/// `framed`: shown at the left of a wide screen, beside what is opened from it;
/// it then has no bottom bar of its own, and its timetable is a little taller.
///
/// Everything comes from the environment, never from globals: the
/// introduction shows this view on a little phone with a store, a clock and a
/// router of its own.
struct WeekView: View {
    var framed = false
    /// Open scrolled to this day's card ("2026-04-15"): the introduction's example does.
    var startAt: String? = nil
    @Environment(Program.self) private var program
    @Environment(SimClock.self) private var clock
    @Environment(Router.self) private var router
    @Environment(UserStore.self) private var user
    @State private var width: CGFloat = 0

    /// The id of the Now bar's place on today's card, to scroll to.
    static let nowID = "week-now"

    /// 44 points high on the site, in a bar 57 high; here as high as the navigation bar allows.
    private static let logoHeight: CGFloat = 38
    private static let logoAspect: CGFloat = {
        guard let size = UIImage(named: "Logo")?.size, size.height > 0 else { return 3 }
        return size.width / size.height
    }()

    var body: some View {
        let metrics = HeatMetrics.of(framed: framed, width: width)
        let now = clock.now
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: Theme.cardGap) {
                    ForEach(program.days) { day in
                        WeekDayCard(day: day, metrics: metrics, now: day.date == now.day ? now : nil)
                            .id(day.date)
                    }
                    Text("Simulated time: \(now.weekday) \(now.ampm)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.fainter)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16 - Theme.cardGap)
                }
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 12)
                .padding(.bottom, framed ? 16 : 20)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .background(Theme.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !framed { BottomBar(onNow: { scrollToNow(proxy, animated: true) }) }
            }
            .onChange(of: router.weekNow) { _, _ in
                if framed { scrollToNow(proxy, animated: true) }
            }
            .task {
                WeekLaunch.apply(user: user)
                if let day = startAt ?? WeekLaunch.scrolledTo { proxy.scrollTo(day, anchor: .top) }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                // (the bar offers its items little width: the logo gets its own, from its proportions)
                Image("Logo")
                    .resizable()
                    .frame(width: Self.logoHeight * Self.logoAspect, height: Self.logoHeight)
                    .accessibilityLabel(program.conference)
            }
            .withoutGlass()
            ToolbarItem(placement: .topBarTrailing) {
                Button { router.open(.search) } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search the whole program")
            }
        }
    }

    /// The Now button (scrollToNow on the site): to the Now bar on today's
    /// timetable; with none (not a conference day), to the first day that has
    /// not finished, or the last one.
    private func scrollToNow(_ proxy: ScrollViewProxy, animated: Bool) {
        let now = clock.now
        let target: String
        let anchor: UnitPoint
        if let today = program.day(now.day), !today.heat.isEmpty {
            (target, anchor) = (Self.nowID, .center)
        } else if let day = program.days.first(where: { $0.end >= now }) ?? program.days.last {
            (target, anchor) = (day.date, .top)
        } else {
            return
        }
        if animated {
            withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(target, anchor: anchor) }
        } else {
            proxy.scrollTo(target, anchor: anchor)
        }
    }
}

/// A day's card: its name, "Today" on the clock's day, a chevron, and its timetable.
private struct WeekDayCard: View {
    let day: Day
    let metrics: HeatMetrics
    /// The clock's time, on today's card only.
    let now: WallTime?
    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router

    var body: some View {
        let timeWidth = metrics.timeWidth(day)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(CalendarDay.title(day.date))
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Theme.text)
                    if now != nil {
                        Text("Today")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.blue)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Theme.blue.opacity(0.1), in: Capsule())
                    }
                }
                Spacer(minLength: 0)
                Text("›").font(.system(size: 22)).foregroundStyle(Theme.chevron)
            }
            if !day.heat.isEmpty {
                HeatCanvas(day: day, paint: HeatPaint.of(day, user: user), metrics: metrics, timeWidth: timeWidth,
                           now: now, onTapBlock: open)
                    .equatable()
                    .overlay(alignment: .topLeading) { nowMark(timeWidth: timeWidth) }
                    .padding(.top, 10)
            }
        }
        .padding(12)
        .card()
        .contentShape(Rectangle())
        .onTapGesture { open(nil) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now != nil ? "\(CalendarDay.title(day.date)), Today" : CalendarDay.title(day.date))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open(nil) }
    }

    /// A tap on a block opens the day scrolled to that time; anywhere else on
    /// the card opens the day. (On a phone the site does not open single
    /// sessions from here; neither do we.)
    private func open(_ block: HeatBlock?) {
        router.openFromWeek(.day(day.date, at: block.map { .time($0.start.hhmm) }))
    }

    /// An invisible mark where the Now bar is, for the Now button to scroll to.
    @ViewBuilder private func nowMark(timeWidth: CGFloat) -> some View {
        if let now, let y = HeatCanvas.nowY(day, now: now, metrics: metrics, tops: metrics.tops(day)) {
            Color.clear
                .frame(width: 1, height: 1)
                .id(WeekView.nowID)
                .padding(.top, max(0, y))
                .padding(.leading, timeWidth)
                .accessibilityHidden(true)
        }
    }
}

private extension ToolbarContent {
    /// The logo stands on the bar by itself, without the bubble iOS 26 puts behind toolbar items.
    @ToolbarContentBuilder func withoutGlass() -> some ToolbarContent {
        if #available(iOS 26.0, *) { sharedBackgroundVisibility(.hidden) } else { self }
    }
}

/// Launch arguments of the week view's own, for taking pictures of it:
///   -weekAt 2026-04-16   open scrolled to that day's card
///   -weekBlank 1         forget the scores (with -demo 1, which skips the
///                        introduction: the week as someone without scores sees it)
private enum WeekLaunch {
    static var scrolledTo: String? { UserDefaults.standard.string(forKey: "weekAt") }

    @MainActor
    static func apply(user: UserStore) {
        guard UserDefaults.standard.bool(forKey: "weekBlank"), user.hasScores else { return }
        user.setScores([:], version: user.scoresVersion)
    }
}
