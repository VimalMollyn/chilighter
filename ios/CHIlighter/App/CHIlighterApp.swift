import SwiftUI

@main
struct CHIlighterApp: App {
    @Environment(\.scenePhase) private var scenePhase
    private let services = Services.make()

    var body: some Scene {
        WindowGroup {
            if let services {
                RootView()
                    .environment(services.program)
                    .environment(services.user)
                    .environment(services.clock)
                    .environment(services.router)
                    .tint(Theme.blue)
                    .preferredColorScheme(.light)
                    .task { await services.started() }
            } else {
                MissingDataView()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { services?.clock.tick() } else { services?.user.saveNow() }
        }
    }
}

/// What every screen shares: the program, the user's own things, the clock and where the app is.
@MainActor
final class Services {
    let program: Program
    let user: UserStore
    let clock: SimClock
    let router: Router

    private init(program: Program) {
        self.program = program
        if DebugLaunch.fresh {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("state.json"))
            ["sim.start", "sim.since"].forEach { UserDefaults.standard.removeObject(forKey: $0) }
        }
        user = UserStore()
        clock = DebugLaunch.now.map { SimClock(fixed: $0) } ?? SimClock(defaultStart: program.defaultNow)
        router = Router()

        if DebugLaunch.demo, let demo = program.loadDemo() {
            user.setScores(demo.scoresByID, version: program.version)
            if user.profile == nil {
                user.profile = Profile(author: nil, keywords: demo.keywords.map { Keyword(k: $0, auto: false) })
            }
        }
        for key in DebugLaunch.stars {
            if let id = Int(key) {
                if !user.isStarred(id) { user.toggleStar(id) }
            } else {
                user.setStarred(true, group: key, members: [])
            }
        }
        router.path = DebugLaunch.routes
        router.showIntroduction = user.isFirstRun || DebugLaunch.intro
    }

    static func make() -> Services? {
        Program.bundled.map { Services(program: $0) }
    }

    /// Once the first screen is up.
    func started() async {
        program.loadDetails()
        // The scores on this device were made for another program: make them again.
        if user.scoresVersion != program.version, user.profile != nil, !DebugLaunch.demo {
            await Scoring.refresh(program: program, user: user)
        }
    }
}

/// The app was built without its program (ios/Data is made by scripts/build_ios_data.py).
private struct MissingDataView: View {
    var body: some View {
        VStack(spacing: 10) {
            Text("Program data not found").font(.headline)
            Text("Run scripts/build_ios_data.py, then build the app again.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
    }
}
