import SwiftUI

/// Everything about one paper, then its first page (the website's Content
/// view, _content_page). Its bottom bar holds the paper's own actions:
/// Calendar, Map, PDF and Settings.
struct PaperView: View {
    let itemID: Int
    @Environment(Program.self) private var program

    var body: some View {
        if let item = program.item(itemID), let session = program.session(of: item) {
            PaperPage(item: item, session: session)
        } else {
            ScrollView {
                PageNote(text: "No such item.").padding(.horizontal, 10).padding(.top, 12)
            }
            .pageChrome(title: "Paper")
        }
    }
}

private struct PaperPage: View {
    let item: Item
    let session: Session

    @Environment(Program.self) private var program
    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router

    @State private var showsAffiliations = UserDefaults.standard.bool(forKey: "paperAffiliations")
    @State private var abstractOpen = UserDefaults.standard.bool(forKey: "paperAbstract")
    @State private var choosingCalendar = false

    /// The talk's own time, or its session's.
    private var start: WallTime { item.start ?? session.start }
    private var end: WallTime { item.end ?? session.end }

    var body: some View {
        // (-paperNoDetails 1 shows the page as it is before the details arrive, for pictures)
        let details = UserDefaults.standard.bool(forKey: "paperNoDetails") ? nil : program.details?.item(item.id)
        ScrollView {
            VStack(spacing: 0) {
                card(details)
                if item.hasThumb { firstPage.padding(.top, 10) }
            }
            .padding(.horizontal, Theme.pageMargin)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .pageChrome()
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .task { await debugCalendar() }
    }

    // MARK: The card

    private func card(_ details: ItemDetails?) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ScoreBar(score: user.hasScores ? user.scoreText(item.id) : nil,
                     tier: user.tier(item.id), starred: user.isStarred(item.id)) {
                user.toggleStar(item.id)
            }
            VStack(alignment: .leading, spacing: 0) {
                headline.padding(.init(top: 12, leading: 12, bottom: 0, trailing: 12))
                VStack(alignment: .leading, spacing: 0) {
                    PaperAuthors(item: item, people: details?.people, showsAffiliations: $showsAffiliations)
                    whereAndWhen.padding(.top, 8)
                    if let abstract = details?.abstract, !abstract.isEmpty { self.abstract(abstract) }
                }
                .padding(.init(top: 10, leading: 12, bottom: 6, trailing: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let award = item.award {
                HStack(spacing: 3) {
                    AwardIcon(award: award, size: 11)
                    Text(award.label)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(award == .best ? Theme.goldText : Theme.secondary)
                .padding(.bottom, 3)
                .accessibilityElement(children: .combine)
            }
            Text(item.title)
                .font(.system(size: 17, weight: .bold))
                .kerning(-0.1)
                .lineSpacing(1)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The session (opens it), then the day and time (opens the day) and the room,
    /// set off by a hairline.
    private var whereAndWhen: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { router.open(.session(session.id)) } label: {
                Text(session.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.blue)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button { router.open(.day(session.day)) } label: {
                    Text(end > start ? "\(start.dayAndTime)–\(end.hhmm)" : start.dayAndTime)
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.blue)
                }
                .buttonStyle(.plain)
                if !session.room.isEmpty {
                    Text("·").foregroundStyle(Theme.fainter).accessibilityHidden(true)
                    Text(session.room).foregroundStyle(Theme.secondary)
                }
            }
            .font(.system(size: 13))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
    }

    private func abstract(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { abstractOpen.toggle() } label: {
                HStack {
                    Text("Abstract").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    Text("›").font(.system(size: 17)).foregroundStyle(Theme.fainter)
                        .rotationEffect(.degrees(abstractOpen ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(abstractOpen ? "Shown" : "Hidden")
            if abstractOpen {
                Text(text)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundStyle(Theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.bottom, 8)
            }
        }
        .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
    }

    // MARK: The first page

    /// Large, with the award's badge just inside its corner: the way into the PDF.
    private var firstPage: some View {
        Button { if let url = item.pdfURL { CalendarAdder.openInApp(url) } } label: {
            Thumbnail(name: item.thumb)
                .aspectRatio(371.0 / 480.0, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    if let award = item.award { AwardBadge(award: award, diameter: 46).padding(10) }
                }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 528)
        .background(Theme.card)
        .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
        .accessibilityLabel("First page of the paper — open the PDF")
    }

    // MARK: The bottom bar

    private var actions: some View {
        HStack(spacing: 0) {
            action("Calendar", Image(systemName: "calendar.badge.plus")) { calendarTapped() }
                .confirmationDialog("Add to calendar", isPresented: $choosingCalendar, titleVisibility: .visible) {
                    ForEach(CalendarEvent.choices, id: \.key) { choice in
                        Button(choice.name) {
                            user.calendar = choice.key
                            CalendarAdder.add(event, to: choice.key)
                        }
                    }
                }
            if session.hasMap {
                Spacer(minLength: 0)
                action("Map", Image(systemName: "map")) { router.open(.map(room: session.roomId)) }
            }
            if let pdf = item.pdfURL {
                Spacer(minLength: 0)
                action("PDF", nil) { CalendarAdder.openInApp(pdf) }
            }
            Spacer(minLength: 0)
            action("Settings", Image(systemName: "gearshape")) { router.open(.settings) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Theme.line.frame(height: 0.5) }
    }

    /// One of the bar's buttons: 56 x 40, the symbol over its name, grey. `symbol`
    /// nil: the PDF sheet.
    private func action(_ name: String, _ symbol: Image?, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 1) {
                Group {
                    if let symbol { symbol.font(.system(size: 19, weight: .regular)) } else { PDFSymbol() }
                }
                .frame(height: 24)
                Text(name).font(.system(size: 9, weight: .semibold)).kerning(0.2)
            }
            .frame(width: 56, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.secondary)
    }

    // MARK: Calendar

    private var event: CalendarEvent { CalendarEvent(item: item, session: session, timeZone: program.timeZone) }

    /// Straight to the remembered calendar; with none yet, ask which (and remember it).
    private func calendarTapped() {
        if CalendarEvent.choices.contains(where: { $0.key == user.calendar }) {
            CalendarAdder.add(event, to: user.calendar)
        } else {
            choosingCalendar = true
        }
    }

    /// -paperCalendar choose: open the choice of calendars; -paperCalendar apple:
    /// open the system's new-event sheet (for pictures, which cannot be tapped to).
    @MainActor private static var debugCalendarDone = false

    private func debugCalendar() async {
        guard let what = UserDefaults.standard.string(forKey: "paperCalendar"), !Self.debugCalendarDone else { return }
        Self.debugCalendarDone = true
        try? await Task.sleep(nanoseconds: 800_000_000)
        if what == "choose" { choosingCalendar = true } else { CalendarAdder.add(event, to: what) }
    }
}

/// The website's PDF icon: a sheet with a folded corner and a "PDF" band across it.
private struct PDFSymbol: View {
    var body: some View {
        Image(systemName: "doc")
            .font(.system(size: 19, weight: .regular))
            .overlay(alignment: .center) {
                Text("PDF")
                    .font(.system(size: 6, weight: .heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 1.5)
                    .padding(.vertical, 0.5)
                    .background(Theme.secondary, in: RoundedRectangle(cornerRadius: 1.5))
                    .offset(x: -3, y: 2)
            }
            .accessibilityHidden(true)
    }
}
