import SwiftUI

/// The week view with everything else opened on top of it. On a wide screen
/// (1000 points and up: a tablet on its side) the week stays on show at the
/// left, 40% of the width, and what is opened from it is shown beside it.
struct RootView: View {
    @Environment(Router.self) private var router

    var body: some View {
        @Bindable var router = router
        GeometryReader { geo in
            let wide = geo.size.width >= 1000
            Group {
                if wide {
                    HStack(spacing: 0) {
                        NavigationStack { WeekView(framed: true) }
                            .frame(width: max(320, geo.size.width * 0.4))
                        Rectangle().fill(Theme.field).frame(width: 1).ignoresSafeArea()
                        NavigationStack(path: $router.path) {
                            EmptyPaneView().navigationDestination(for: Route.self, destination: destination)
                        }
                    }
                } else {
                    NavigationStack(path: $router.path) {
                        WeekView(framed: false).navigationDestination(for: Route.self, destination: destination)
                    }
                }
            }
            .onChange(of: wide, initial: true) { _, now in router.isSplit = now }
        }
        .background(Theme.page)
        .fullScreenCover(isPresented: $router.showIntroduction) {
            OnboardingView()
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case let .day(date, at): DayView(date: date, anchor: at)
        case let .session(id): SessionView(sessionID: id)
        case let .item(id): PaperView(itemID: id)
        case let .author(id): AuthorView(authorID: id)
        case let .affiliation(name): AffiliationView(name: name)
        case .search: SearchView()
        case .starred: StarredView()
        case let .map(room): VenueMapView(room: room)
        case .settings: SettingsView()
        }
    }
}

/// What the pane beside the week shows before anything is opened in it.
private struct EmptyPaneView: View {
    var body: some View {
        Text("Pick a day or a session on the left.")
            .font(.system(size: 15))
            .foregroundStyle(Theme.faint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.page)
            .safeAreaInset(edge: .bottom, spacing: 0) { BottomBar() }
            .toolbar(.hidden, for: .navigationBar)
    }
}
