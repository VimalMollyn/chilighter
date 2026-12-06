import SwiftUI

/// Who you are, your keywords and the app's options (the website's
/// /chi27/settings, apps/chi27.py 1500-1740). Every card in the site's order.
///
/// Launch arguments for pictures (read here, beside the app's own):
///   -settingsOpen "calendar,advanced"   unfold those cards
///   -settingsScroll keywords|calendar|starred|advanced|reset|bottom   open scrolled to that card
///   -settingsReset 1                    the reset question already asked
///   -settingsPick 1                     with -query, pick the first person found
struct SettingsView: View {
    @Environment(UserStore.self) private var user
    @Environment(Program.self) private var program
    @State private var model: SettingsModel?

    var body: some View {
        Group {
            if let model { SettingsPage(model: model) } else { Theme.page }
        }
        .pageChrome(title: "Settings", search: false)
        .onAppear {
            if model == nil { model = SettingsModel(user: user, program: program, onboarding: false) }
        }
    }
}

private struct SettingsPage: View {
    @Bindable var model: SettingsModel
    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router

    private static let debugOpen = Set((UserDefaults.standard.string(forKey: "settingsOpen") ?? "").split(separator: ",").map(String.init))

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 0) {
                        CardHeading("Helping you navigate CHI").padding(.bottom, 10)
                        Text("The CHI program has grown to thousands of papers, posters, workshops, meetups, and more. "
                             + "This app helps you find content relevant to you. Search for your name below and manually "
                             + "add keywords if needed. We'll color code the entire program by personal relevance. "
                             + "This is all done locally. We do not save any data about you.")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.text2)
                            .lineSpacing(3.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .settingsCard()
                    RelevanceScaleCard()
                    FindYourselfCard(model: model)
                    KeywordsCard(model: model).id("keywords")
                    CalendarCard(open: Self.debugOpen.contains("calendar")).id("calendar")
                    StarredExportCard().id("starred")
                    AdvancedCard(open: Self.debugOpen.contains("advanced")).id("advanced")
                    Button { router.back() } label: {
                        Text("Done")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Theme.text, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    Text("Your keywords and scores stay on this device. Looking yourself up sends your name or "
                         + "ORCID iD from your device to OpenAlex, a public index of research papers.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.faint)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.init(top: 2, leading: 6, bottom: 8, trailing: 6))
                    Button {
                        // (it ends where Done would have gone)
                        router.back()
                        router.showIntroduction = true
                    } label: {
                        Text("Show the introduction again")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.blue)
                            .frame(maxWidth: .infinity)
                            .padding(.init(top: 6, leading: 0, bottom: 24, trailing: 0))
                    }
                    .buttonStyle(.plain)
                    .id("bottom")
                }
                .padding(.horizontal, Theme.pageMargin)
                .padding(.top, 12)
                .padding(.bottom, 56)
            }
            .scrollDismissesKeyboard(.interactively)
            .task {
                guard let to = UserDefaults.standard.string(forKey: "settingsScroll") else { return }
                try? await Task.sleep(nanoseconds: 300_000_000)
                proxy.scrollTo(to, anchor: to == "bottom" ? .bottom : .top)
            }
        }
        .task {
            // (for pictures: type a name as if by hand, and pick the first person found)
            let q = DebugLaunch.query
            guard !q.isEmpty else { return }
            model.typeWho(q)
            guard UserDefaults.standard.bool(forKey: "settingsPick") else { return }
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if let first = model.results.first { model.pick(first); return }
            }
        }
    }
}

// MARK: - Folded cards

/// A card that opens and closes on its heading (.set-fold): the heading, the
/// current value if any, and a chevron that turns when open.
private struct FoldCard<Content: View>: View {
    let title: String
    var value: String = ""
    @Binding var open: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeInOut(duration: 0.15)) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    CardHeading(title).frame(maxWidth: .infinity, alignment: .leading)
                    if !value.isEmpty {
                        Text(value).font(.system(size: 14)).foregroundStyle(Theme.secondary)
                    }
                    Text("›")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.chevron)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(value)
            .accessibilityHint(open ? "Folds this card" : "Opens this card")
            if open { content() }
        }
        .settingsCard()
    }
}

/// Which calendar the Calendar button on a paper adds to. Folded; its heading
/// shows the current choice, and picking one folds it again.
private struct CalendarCard: View {
    @Environment(UserStore.self) private var user
    @State var open: Bool

    private static let options = [("", "Ask me each time"), ("apple", "Apple Calendar"), ("google", "Google Calendar"),
                                  ("ms365", "Microsoft 365"), ("outlookcom", "Outlook.com"), ("yahoo", "Yahoo Calendar"),
                                  ("ical", "Calendar file (iCal)")]
    private static let names = ["apple": "Apple Calendar", "google": "Google Calendar", "ms365": "Microsoft 365",
                                "outlookcom": "Outlook.com", "yahoo": "Yahoo Calendar", "ical": "Calendar file"]

    var body: some View {
        let cur = Self.names[user.calendar] != nil ? user.calendar : ""
        FoldCard(title: "Calendar app", value: Self.names[cur] ?? "Ask each time", open: $open) {
            VStack(spacing: 0) {
                ForEach(Self.options, id: \.0) { key, label in
                    Button {
                        user.calendar = key
                        withAnimation(.easeInOut(duration: 0.15)) { open = false }
                    } label: {
                        HStack {
                            Text(label)
                            Spacer()
                            if key == cur { Text("✓") }
                        }
                        .font(.system(size: 15, weight: key == cur ? .semibold : .regular))
                        .foregroundStyle(key == cur ? Theme.blue : Theme.text)
                        .padding(.horizontal, 2)
                        .frame(height: 42)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
                    .accessibilityAddTraits(key == cur ? .isSelected : [])
                }
            }
            .padding(.top, 10)
        }
    }
}

// MARK: - Starred

/// How many papers are starred, and the CSV file of them for the share sheet.
private struct StarredExportCard: View {
    @Environment(UserStore.self) private var user
    @Environment(Program.self) private var program
    @State private var note: SettingsModel.Status?
    @State private var busy = false
    @State private var shared: ShareFile?

    var body: some View {
        let ids = user.starred
        let n = ids.filter { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }.count
        let count = n > 0 ? "\(n)" + (n == 1 ? " paper starred." : " papers starred.")
            : ids.isEmpty ? "Nothing starred yet." : "No papers starred yet."
        VStack(alignment: .leading, spacing: 0) {
            CardHeading("Starred").padding(.bottom, 10)
            StatusLine(status: note ?? .init(text: count), top: 0).padding(.bottom, 10)
            FilledButton(title: "Export as CSV", wide: true, disabled: ids.isEmpty || busy) { export() }
        }
        .settingsCard()
        .sheet(item: $shared) { file in ShareSheet(url: file.url).ignoresSafeArea() }
    }

    private func export() {
        busy = true
        note = .init(text: "Preparing the file…")
        guard let made = StarredCSV.make(program: program, user: user) else {
            note = .init(text: "Could not prepare the file. Check your connection and try again.", error: true)
            busy = false
            return
        }
        // (the leading mark tells Excel the file is UTF-8)
        let text = made.text.hasPrefix("\u{FEFF}") ? made.text : "\u{FEFF}" + made.text
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chi2027-starred.csv")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            note = .init(text: "Could not prepare the file. Check your connection and try again.", error: true)
            busy = false
            return
        }
        shared = ShareFile(url: url)
        let k = made.rows
        note = .init(text: "Exported \(k)" + (k == 1 ? " row" : " rows") + " to chi2027-starred.csv.")
        busy = false
    }
}

private struct ShareFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// The system's share sheet, for a file.
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Advanced options

/// Folded, at the bottom: things only needed to try the prototype out.
private struct AdvancedCard: View {
    @State var open: Bool

    var body: some View {
        FoldCard(title: "Advanced options", open: $open) {
            VStack(alignment: .leading, spacing: 0) {
                SimTimePart().padding(.top, 12)
                TierPart().foldMore()
                ResetPart().foldMore().id("reset")
            }
        }
    }
}

private extension View {
    /// A further part of a folded card (.fold-more): a line above it.
    func foldMore() -> some View {
        padding(.top, 14)
            .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
            .padding(.top, 18)
    }
}

/// A part's heading row (.set-head): its title, and a button at the right.
private struct PartHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack {
            FoldTitle(title)
            Spacer()
            trailing()
        }
        .padding(.bottom, 10)
    }
}

/// The program is last year's, so the app pretends the conference is on: from
/// which day and time the clock runs.
private struct SimTimePart: View {
    @Environment(SimClock.self) private var clock
    @Environment(Program.self) private var program

    private static let utc = TimeZone(identifier: "UTC")!

    var body: some View {
        let now = clock.now
        VStack(alignment: .leading, spacing: 0) {
            PartHead(title: "Simulate conference time") {
                if !clock.isDefault { LinkButton("Reset") { clock.reset() } }
            }
            HStack(spacing: 6) {
                ForEach(program.dayDates, id: \.self) { date in
                    let on = date == now.day
                    Button { clock.set(WallTime(date + "T" + now.hhmm)) } label: {
                        Text(CalendarDay.short(date))
                            .font(.system(size: 14, weight: on ? .semibold : .medium))
                            .lineLimit(1)
                            .foregroundStyle(on ? .white : Theme.text)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(on ? Theme.blue : Theme.chip, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Simulated day")
            HStack(spacing: 12) {
                Text("Time").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                DatePicker("", selection: timeBinding(now), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .environment(\.timeZone, Self.utc)
                    .accessibilityLabel("Simulated time of day")
            }
            .padding(.top, 10)
        }
    }

    /// The time of day as a Date on a fixed day, in UTC, for the time picker.
    private func timeBinding(_ now: WallTime) -> Binding<Date> {
        Binding(
            get: { Date(timeIntervalSince1970: Double(now.minutes * 60)) },
            set: { date in
                let m = Int(date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400) / 60)
                clock.set(WallTime(day: now.day, minutes: (m + 1440) % 1440))
            })
    }
}

/// Where each colour starts on the relevance scale: the scale with a handle
/// on each boundary, in whole points, a handle pushing its neighbours along.
private struct TierPart: View {
    @Environment(UserStore.self) private var user

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PartHead(title: "Color thresholds") {
                if user.tiers != UserStore.defaultTiers { LinkButton("Reset") { user.setTiers(UserStore.defaultTiers) } }
            }
            TierSlider()
        }
    }
}

private struct TierSlider: View {
    @Environment(UserStore.self) private var user
    /// the handle last moved, drawn on top so it can be picked up again where two meet
    @State private var top = 2

    private static let names = ["Yellow", "Orange", "Red"]
    private let inset: CGFloat = 13

    var body: some View {
        let tiers = user.tiers
        VStack(spacing: 0) {
            GeometryReader { geo in
                let room = geo.size.width - 2 * inset
                ZStack(alignment: .topLeading) {
                    ScaleBars(tiers: tiers, gap: 0, height: 16)
                        .padding(.horizontal, inset)
                        .padding(.top, 6)
                    ForEach([0, 1, 2].sorted { a, _ in a != top }, id: \.self) { i in
                        Circle()
                            .fill(.white)
                            .overlay(Circle().strokeBorder(Theme.text, lineWidth: 2))
                            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                            .frame(width: 26, height: 26)
                            .position(x: inset + room * CGFloat(tiers[i]) / 100, y: 14)
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("tiers")).onChanged { g in
                                let v = Int(Scoring.jsRound(Double((g.location.x - inset) / max(1, room)) * 10))
                                move(i, to: max(0, min(10, v)) * 10)
                            })
                            .zIndex(i == top ? 2 : 1)
                            .accessibilityElement()
                            .accessibilityLabel("\(Self.names[i]) starts at this score")
                            .accessibilityValue("\(tiers[i] / 10)")
                            .accessibilityAdjustableAction { dir in
                                move(i, to: max(0, min(100, tiers[i] + (dir == .increment ? 10 : -10))))
                            }
                    }
                }
                .coordinateSpace(name: "tiers")
            }
            .frame(height: 28)
            ScaleTicks(tiers: tiers)
                .padding(.horizontal, inset)
                .padding(.top, 12 - 6)
        }
    }

    private func move(_ i: Int, to v: Int) {
        var t = user.tiers
        t[i] = v
        // keep yellow <= orange <= red: a handle pushes its neighbours along
        for j in stride(from: i + 1, to: 3, by: 1) { t[j] = max(t[j], t[j - 1]) }
        for j in stride(from: i - 1, through: 0, by: -1) { t[j] = min(t[j], t[j + 1]) }
        top = i
        user.setTiers(t)
    }
}

/// Start over: forget everything the app keeps on this device, after asking
/// (in the page itself). Then back to the week, with the introduction.
private struct ResetPart: View {
    @Environment(UserStore.self) private var user
    @Environment(SimClock.self) private var clock
    @Environment(Router.self) private var router
    @State private var asking = UserDefaults.standard.bool(forKey: "settingsReset")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PartHead(title: "Reset the app") { EmptyView() }
            Text("Removes your name, keywords, stars and settings from this device and starts again from the introduction.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 10)
            if !asking {
                redButton("Reset the app…", filled: false) { asking = true }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Are you sure? This cannot be undone.")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    HStack(spacing: 14) {
                        redButton("Yes, reset everything", filled: true) {
                            user.reset()
                            clock.reset()
                            router.home()
                            router.showIntroduction = true
                        }
                        LinkButton("Cancel") { asking = false }
                    }
                }
            }
        }
    }

    private func redButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(filled ? .white : Theme.red)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(filled ? Theme.red : .white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.red, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
