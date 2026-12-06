import Foundation
import Observation

/// Where a Day view should be scrolled to when it opens.
enum DayAnchor: Hashable {
    /// the Now line (or, with none, the first session that has not finished)
    case now
    /// the sessions starting at this time, "09:00" (a tap on a block of the week's timetable)
    case time(String)
}

/// Every screen that can be opened from another.
enum Route: Hashable {
    /// "2026-04-15"
    case day(String, at: DayAnchor? = nil)
    /// "s12" / "e345"
    case session(String)
    /// a paper (or any other item), by id
    case item(Int)
    /// a person, by id
    case author(Int)
    /// an institution, by name
    case affiliation(String)
    case search
    case starred
    /// the floor plans; with a room, opened at that room's floor with a pin on it
    case map(room: Int? = nil)
    case settings
}

/// Where the app is. The week view is the root; `path` is what has been opened on top of it.
///
/// Views get it from the environment: `@Environment(Router.self) private var router`
/// and open things with `router.open(.session("s12"))`.
@MainActor
@Observable
final class Router {
    var path: [Route] = []
    /// The introduction (a first run, or "Show the introduction again" in Settings).
    var showIntroduction = false
    /// On a wide screen the week stays on show at the left and `path` is the pane beside it.
    var isSplit = false
    /// Goes up by one each time Now is pressed beside the week on a wide screen:
    /// the week view watches it and scrolls to its own Now bar as well.
    var weekNow = 0

    /// Open a screen on top of the current one. Search, Starred, Map and
    /// Settings are only ever in the stack once: opening one that is already
    /// there goes back to it.
    func open(_ route: Route) {
        if path.last == route { return }
        if let at = path.firstIndex(where: { $0.isSame(route) }), route.isSingleton {
            path.removeSubrange(at...)
        }
        path.append(route)
    }

    /// Open something from the week view. On a wide screen it replaces whatever
    /// the pane beside the week was showing.
    func openFromWeek(_ route: Route) {
        if isSplit { path = [route] } else { open(route) }
    }

    /// Back to the week.
    func home() { path.removeAll() }

    func back() { if !path.isEmpty { path.removeLast() } }
}

private extension Route {
    var isSingleton: Bool {
        switch self {
        case .search, .starred, .map, .settings: true
        default: false
        }
    }
    /// The same screen, whatever it was opened with.
    func isSame(_ other: Route) -> Bool {
        switch (self, other) {
        case (.search, .search), (.starred, .starred), (.map, .map), (.settings, .settings): true
        default: self == other
        }
    }
}
