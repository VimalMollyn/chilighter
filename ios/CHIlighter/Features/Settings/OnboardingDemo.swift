import SwiftUI

/// What the introduction's first picture points at, as fractions of the little
/// phone's screen (x across, y down; the screen is the whole 375 x 718 page,
/// the status strip at its top included). Each is the rectangle of the thing
/// on the week view, as the site measures it: the paper session's column of
/// talks (a box is drawn round it), the reddest workshop stripes, the Now line.
/// Read off ref/intro-1.png and checked on the real WeekView with the example
/// scores (shots/intro1.png). The little page is always laid out 375 points
/// wide and scaled, so they hold on any size of phone; they need changing only
/// if the week view's layout or the example data changes.
enum DemoTargets {
    static let session = CGRect(x: 0.804, y: 0.196, width: 0.022, height: 0.082)
    static let workshops = [CGRect(x: 0.427, y: 0.408, width: 0.013, height: 0.093),
                            CGRect(x: 0.489, y: 0.514, width: 0.013, height: 0.094)]
    static let now = CGRect(x: 0.209, y: 0.787, width: 0.733, height: 0.003)
}

/// Step one's picture: the week view on a little phone, the real WeekView
/// (with its bottom bar) with example scores at a fixed time, scaled down and not touchable, and
/// three notes beside it with an arrow from each to what it is about. The
/// notes and arrows come in one after another.
struct OnboardingDemo: View {
    let program: Program
    let demoUser: UserStore
    let demoClock: SimClock
    let demoRouter: Router
    /// a window wider than a phone: a larger picture and larger notes
    let wide: Bool
    let maxHeight: CGFloat

    @State private var width: CGFloat = 0
    @State private var heights: [Int: CGFloat] = [:]
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Kind { case session, workshop, now }
    private static let notes: [(Kind, String)] = [(.session, "Highly relevant paper session"),
                                                  (.workshop, "Highly relevant workshops to attend"),
                                                  (.now, "What\u{2019}s coming up now?")]

    var body: some View {
        let g = geometry
        ZStack(alignment: .topLeading) {
            phone(g)
            ForEach(Array(rows(g).enumerated()), id: \.offset) { i, row in
                Text(row.text)
                    .font(.system(size: wide ? 18 : 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineSpacing(wide ? 1 : 0.8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: max(0, g.notesWidth), alignment: .leading)
                    .background(GeometryReader { p in
                        Color.clear.preference(key: NoteHeights.self, value: [row.index: p.size.height])
                    })
                    .offset(x: g.notesX, y: row.top)
                    .opacity(shown ? 1 : 0)
                    .animation(fade(i), value: shown)
                Arrows(row: row, notesX: g.notesX)
                    .opacity(shown ? 1 : 0)
                    .animation(fade(i), value: shown)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: g.phoneHeight, alignment: .top)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        .onPreferenceChange(NoteHeights.self) { heights = $0 }
        .onAppear { shown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Example: the program, colored by relevance. Highly relevant paper session. "
                            + "Highly relevant workshops to attend. What\u{2019}s coming up now?")
    }

    private func fade(_ i: Int) -> Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.5).delay(Double(i) * 0.9 + 0.2)
    }

    // MARK: Measures

    struct Geometry {
        var phoneWidth: CGFloat
        var screenWidth: CGFloat { phoneWidth - 10 }
        /// the little page is laid out 375 points wide
        var scale: CGFloat { screenWidth / 375 }
        var screenHeight: CGFloat { screenWidth * 718 / 375 }
        var phoneHeight: CGFloat { screenHeight + 10 }
        var notesX: CGFloat
        var notesWidth: CGFloat
        /// a rectangle given in fractions of the screen, in this picture's points
        func place(_ r: CGRect) -> CGRect {
            CGRect(x: 5 + r.minX * screenWidth, y: 5 + r.minY * screenHeight,
                   width: r.width * screenWidth, height: r.height * screenHeight)
        }
    }

    private var geometry: Geometry {
        let w = max(width, 1)
        // (the phone: at most 236 points, or on a wide window as large as fits up to 400)
        let cap = wide ? min(400, max(236, (maxHeight - 270) * 0.522)) : 236
        let phone = min(w * 0.54, cap)
        let gap: CGFloat = wide ? 24 : 14
        return Geometry(phoneWidth: phone, notesX: phone + gap, notesWidth: w - phone - gap)
    }

    struct Row {
        let index: Int
        let text: String
        let targets: [CGRect]
        let session: Bool
        let now: Bool
        let top: CGFloat
        let height: CGFloat
    }

    /// Each note level with what it is about, top to bottom, never overlapping.
    private func rows(_ g: Geometry) -> [Row] {
        let found: [(Int, Kind, String, [CGRect], CGFloat)] = Self.notes.enumerated().map { i, note in
            let t: [CGRect]
            switch note.0 {
            case .session: t = [DemoTargets.session]
            case .workshop: t = DemoTargets.workshops
            case .now: t = [DemoTargets.now]
            }
            let placed = t.map(g.place)
            let mid = placed.reduce(0) { $0 + $1.midY } / CGFloat(max(1, placed.count))
            return (i, note.0, note.1, placed, mid)
        }.sorted { $0.4 < $1.4 }
        var floor: CGFloat = 0
        return found.map { i, kind, text, placed, mid in
            let h = heights[i] ?? 18
            let top = max(floor, mid - h / 2)
            floor = top + h + 14
            return Row(index: i, text: text, targets: placed, session: kind == .session, now: kind == .now, top: top, height: h)
        }
    }

    // MARK: The phone

    private func phone(_ g: Geometry) -> some View {
        let s = g.scale
        return ZStack(alignment: .top) {
            Theme.page
            DemoScreen(program: program, user: demoUser, clock: demoClock, router: demoRouter)
                .frame(width: 375, height: 690)
                .scaleEffect(s, anchor: .topLeading)
                .frame(width: g.screenWidth, height: 690 * s, alignment: .topLeading)
                .offset(y: 28 * s)
            // the status strip with its island
            Theme.page
                .frame(height: 28 * s)
                .overlay {
                    Capsule().fill(Theme.text).frame(width: g.screenWidth * 0.28, height: 28 * s * 0.58)
                }
        }
        .frame(width: g.screenWidth, height: g.screenHeight)
        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        .padding(5)
        .background(Theme.text, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 6)
        .allowsHitTesting(false)
    }
}

private struct NoteHeights: PreferenceKey {
    static let defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// The week view itself, in an environment of its own: example scores, a
/// stopped clock, a router nobody else listens to. Scrolled to the third day,
/// the day before the example's "today", as the site scrolls it.
private struct DemoScreen: View {
    let program: Program
    let user: UserStore
    let clock: SimClock
    let router: Router

    var body: some View {
        let days = program.days
        NavigationStack { WeekView(framed: false, startAt: days.count > 2 ? days[2].date : days.first?.date) }
            .environment(program)
            .environment(user)
            .environment(clock)
            .environment(router)
            .environment(\.colorScheme, .light)
            .ignoresSafeArea()
    }
}

/// A note's arrow (or two), and the box round the paper session: from just
/// left of the note to beside the thing, as a gentle curve with a tip.
private struct Arrows: View {
    let row: OnboardingDemo.Row
    let notesX: CGFloat

    var body: some View {
        Canvas { ctx, _ in
            let x0 = notesX - 6, y0 = row.top + min(row.height / 2, 17)
            for r in row.targets {
                // where it lands: beside a session's box or a stripe, or on the Now line near its end
                let x1 = row.now ? r.minX + r.width * 0.86 : r.maxX + (row.session ? 5 : 3)
                // (a stripe is met near its top: its block's label sits across its middle)
                let y1 = r.minY + r.height * (row.session || row.now ? 0.5 : 0.2)
                let bend = max(12, (x0 - x1) * 0.4)
                var p = Path()
                p.move(to: CGPoint(x: x0, y: y0))
                p.addCurve(to: CGPoint(x: x1, y: y1), control1: CGPoint(x: x0 - bend, y: y0),
                           control2: CGPoint(x: x1 + bend, y: y1))
                ctx.stroke(p, with: .color(Theme.text), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                // the tip (the site's marker: 7 stroke widths across, pointing along the curve's end)
                let u = 1.6 * 0.7, dir = atan2(y1 - y1, x1 - (x1 + bend))
                var tip = Path()
                tip.move(to: CGPoint(x: -8.5 * u, y: -4.5 * u))
                tip.addLine(to: CGPoint(x: 1.5 * u, y: 0))
                tip.addLine(to: CGPoint(x: -8.5 * u, y: 4.5 * u))
                tip.closeSubpath()
                ctx.fill(tip.applying(CGAffineTransform(rotationAngle: dir).concatenating(.init(translationX: x1, y: y1))),
                         with: .color(Theme.text))
                if row.session {
                    ctx.stroke(Path(roundedRect: r.insetBy(dx: -2, dy: -2), cornerRadius: 3),
                               with: .color(Theme.text), lineWidth: 1.8)
                }
            }
        }
    }
}
