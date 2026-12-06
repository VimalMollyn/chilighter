import Foundation
import Observation

/// The clock the app goes by. The program is last year's, so the app pretends
/// the conference is on: the clock starts at a chosen day and time (Settings >
/// Advanced options; mid-morning of the middle day unless changed) and then
/// runs at normal speed. When it would run past midnight it starts over from
/// the chosen time, so coming back days later does not land after the
/// conference. (The same rules as chi27Now on the website.)
///
/// Views get it from the environment: `@Environment(SimClock.self) private var clock`.
/// Reading `clock.now` in a view redraws it when the minute changes.
@MainActor
@Observable
final class SimClock {
    /// The time it is, to the minute.
    private(set) var now: WallTime
    /// "2026-04-15"
    var today: String { now.day }

    /// Where the clock starts unless another time is chosen.
    let defaultStart: WallTime
    /// The chosen start (the default if none was chosen).
    private(set) var start: WallTime
    var isDefault: Bool { start == defaultStart }
    /// A clock that does not run (the introduction's example, a test).
    let isFixed: Bool

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var timer: Timer?
    private static let startKey = "sim.start", sinceKey = "sim.since"

    /// The running clock, kept on this device.
    init(defaultStart: WallTime, defaults: UserDefaults = .standard) {
        self.defaultStart = defaultStart
        self.defaults = defaults
        isFixed = false
        let saved = defaults.string(forKey: Self.startKey) ?? ""
        let chosen = WallTime.isValid(saved) ? WallTime(saved) : defaultStart
        start = chosen
        now = chosen
        now = read()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// A clock stopped at one time.
    init(fixed: WallTime) {
        defaultStart = fixed
        start = fixed
        now = fixed
        isFixed = true
        defaults = .standard
    }

    /// Look at the time again (every few seconds, and when the app comes back to the front).
    func tick() {
        guard !isFixed else { return }
        let t = read()
        if t != now { now = t }
    }

    /// Start the clock from this day and time.
    func set(_ time: WallTime) {
        guard !isFixed, WallTime.isValid(time.raw) else { return }
        if time == defaultStart { defaults.removeObject(forKey: Self.startKey) } else { defaults.set(time.raw, forKey: Self.startKey) }
        defaults.set(Date().timeIntervalSince1970, forKey: Self.sinceKey)
        start = time
        now = time
    }

    /// Back to the default start.
    func reset() { set(defaultStart) }

    private func read() -> WallTime {
        let real = Date().timeIntervalSince1970
        let since = defaults.object(forKey: Self.sinceKey) as? Double
        if let since, since <= real {
            let minutes = start.minutes + Int((real - since) / 60)
            if minutes < 24 * 60 { return WallTime(day: start.day, minutes: minutes) }
        }
        // Not started yet, or run past midnight: from the chosen time again.
        defaults.set(real, forKey: Self.sinceKey)
        return start
    }
}
