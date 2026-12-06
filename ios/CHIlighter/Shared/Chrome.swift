import SwiftUI

// What every screen has around its content: the bar at the top (title, Search,
// Home) and the bar at the bottom (page filter, Starred, Now, Map, Settings).

extension View {
    /// The top of a screen opened from the week: a title in the middle of the
    /// bar (with an optional second line under it), and Search and Home at the
    /// right. Also gives the screen the page's background.
    ///
    ///     ScrollView { ... }
    ///         .pageChrome(title: "Wednesday", subtitle: "April 15")
    ///         .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(filter: $filter) }
    func pageChrome(title: String = "", subtitle: String = "", search: Bool = true, home: Bool = true) -> some View {
        modifier(PageChrome(title: title, subtitle: subtitle, search: search, home: home))
    }
}

private struct PageChrome: ViewModifier {
    @Environment(Router.self) private var router
    let title: String
    let subtitle: String
    let search: Bool
    let home: Bool

    func body(content: Content) -> some View {
        content
            .background(Theme.page.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !title.isEmpty {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 0) {
                            Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                            if !subtitle.isEmpty {
                                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.faint).lineLimit(1)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if search {
                        Button { router.open(.search) } label: { Image(systemName: "magnifyingglass") }
                            .accessibilityLabel("Search the whole program")
                    }
                    if home {
                        Button { router.home() } label: { Image(systemName: "house") }
                            .accessibilityLabel("Home")
                    }
                }
            }
    }
}

/// The bar at the bottom of a screen. Put it there with
/// `.safeAreaInset(edge: .bottom, spacing: 0) { BottomBar(...) }`; it stays
/// above the keyboard by itself.
struct BottomBar: View {
    enum Item { case starred, map }

    /// What is typed in the page filter. nil: this screen has nothing to filter, and no box.
    var filter: Binding<String>? = nil
    /// The screen this bar is on, if it is one of the bar's own (its button is then coloured).
    var current: Item? = nil
    /// The room the screen is about (a session's), so that Map opens at it.
    var room: Int? = nil
    /// false where there is nothing to go to (a session that is not on now).
    var showsNow = true
    /// What Now does on this screen. nil: open today's page at the Now line.
    var onNow: (() -> Void)? = nil

    @Environment(Router.self) private var router
    @Environment(Program.self) private var program
    @Environment(SimClock.self) private var clock
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: 4) {
            if let filter {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.faint)
                    TextField("Page filter", text: filter)
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($typing)
                        .accessibilityLabel("Filter this page")
                    if !filter.wrappedValue.isEmpty {
                        Button { filter.wrappedValue = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.fainter)
                        }
                        .accessibilityLabel("Clear the filter")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 38)
                .background(Theme.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.trailing, 4)
            } else {
                Spacer(minLength: 0)
            }
            button("Starred", "list.star", tint: current == .starred ? Theme.star : nil) { router.open(.starred) }
                .accessibilityLabel("Everything you have starred")
            if showsNow {
                button("Now", "clock", tint: nil) {
                    typing = false
                    if router.isSplit { router.weekNow += 1 }
                    if let onNow { onNow() } else { router.open(.day(program.nowDay(today: clock.today), at: .now)) }
                }
                .accessibilityLabel("Jump to what is happening now")
            }
            if !program.floors.isEmpty {
                button("Map", "map", tint: current == .map ? Theme.blue : nil) {
                    router.open(.map(room: program.floor(ofRoom: room) == nil ? nil : room))
                }
                .accessibilityLabel("Floor plans of the venue")
            }
            button("Settings", "gearshape", tint: nil) { router.open(.settings) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Theme.line.frame(height: 0.5) }
    }

    private func button(_ name: String, _ symbol: String, tint: Color?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: symbol).font(.system(size: 19, weight: .regular)).frame(height: 24)
                Text(name).font(.system(size: 9, weight: .semibold)).kerning(0.2)
            }
            .frame(width: 52, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint ?? Theme.secondary)
    }
}

/// "Now", between two red rules: above the talk or the time slot that is on.
struct NowLine: View {
    var body: some View {
        HStack(spacing: 8) {
            rule
            Text("NOW").font(.system(size: 11, weight: .bold)).kerning(0.5).foregroundStyle(Theme.now)
            rule
        }
        .accessibilityLabel("Now")
    }
    private var rule: some View {
        Capsule().fill(Theme.now).frame(height: 2)
    }
}

/// What a screen says when its filter leaves nothing, or it has nothing to show.
struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Theme.faint)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
    }
}

/// The page filter's rule, as on the website: every word typed must appear
/// somewhere in the text (case does not matter).
struct PageFilter {
    private let words: [String]
    init(_ query: String) {
        words = query.lowercased().split(separator: " ").map(String.init)
    }
    var isEmpty: Bool { words.isEmpty }
    func matches(_ text: String) -> Bool {
        guard !words.isEmpty else { return true }
        let text = text.lowercased()
        return words.allSatisfy { text.contains($0) }
    }
    /// What to say when nothing on the page matches.
    static func nothing(_ query: String) -> String {
        "Nothing on this page matches “\(query.trimmingCharacters(in: .whitespaces))”. Use the search button at the top to search the whole program."
    }
}
