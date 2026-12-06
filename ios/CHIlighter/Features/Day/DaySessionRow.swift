import SwiftUI

/// A session's row in the Day view (the site's _session_row): its start time,
/// its kind on a chip, its room; its name; and a dash per item, coloured by
/// relevance. Tapping it opens the session.
struct DaySessionRow: View {
    let row: DayRow
    @Environment(Program.self) private var program
    @Environment(Router.self) private var router
    @Environment(UserStore.self) private var user

    var body: some View {
        let session = row.session
        Button { router.open(.session(session.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(session.start.hhmm)
                        .monospacedDigit()
                        .foregroundStyle(Theme.blue)
                    Text(session.kind)
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Theme.chip, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Spacer(minLength: 0)
                    Text(session.room)
                        .fontWeight(.medium)
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                Text(session.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                dashes
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        }
        .buttonStyle(DayRowButtonStyle())
        .accessibilityLabel("\(session.start.hhmm), \(session.kind), \(session.room), \(session.name)")
    }

    /// Talk sessions keep fixed-width dashes so the nth talk sits in the same
    /// column in every session; other small sessions stretch their few dashes
    /// across the card; big sessions get a grid of equal dashes, two rows at
    /// most, with the total beside it when not all of them can show.
    @ViewBuilder private var dashes: some View {
        let items = row.items
        if items.count > DayRows.gridSlots {
            HStack(alignment: .bottom, spacing: 8) {
                DashCanvas(dashes: paint(items.prefix(DayRows.maxSlots)), layout: .grid)
                if items.count > 24 {
                    Text("\(items.count) total")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.faint)
                        .padding(.bottom, 2)
                        .fixedSize()
                }
            }
            .padding(.top, 2)
        } else if !items.isEmpty {
            DashCanvas(dashes: paint(items[...]),
                       layout: row.session.isTalks ? .talks(columns: program.talkCols) : .fill)
                .padding(.top, 5)
                .padding(.bottom, 3)
        }
    }

    private func paint(_ items: ArraySlice<Item>) -> [Dash] {
        items.map { Dash(tier: UInt8(user.tier($0.id).rawValue), award: $0.award, starred: user.isStarred($0.id)) }
    }
}

/// A row's look while it is pressed (the site's `.sess:active`).
private struct DayRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color(hex: 0xfafafa) : Theme.card,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// One item's dash.
struct Dash: Equatable {
    let tier: UInt8
    let award: Award?
    let starred: Bool
}

/// A row's dashes, drawn in one go.
struct DashCanvas: View, Equatable {
    enum Layout: Equatable {
        /// a talk's dash is 1/columns of the row (at least 48 points), so talks line up across sessions
        case talks(columns: Int)
        /// the dashes share the row
        case fill
        /// as many equal dashes (14 points at least) as fit across, two rows of them
        case grid
    }

    let dashes: [Dash]
    let layout: Layout

    /// Room around the dashes for the symbols on them, which reach past a 5-point dash.
    private static let bleed: CGFloat = 5
    private static let height: CGFloat = 5

    var body: some View {
        DashFrame(count: dashes.count, layout: layout, bleed: Self.bleed) {
            Canvas { ctx, size in draw(&ctx, width: size.width) }
        }
        .accessibilityHidden(true)
    }

    /// How tall the dashes are at this width: one row, or for a grid as many
    /// rows as it fills, two at most (3 + 5 + 7 + 5 + 3).
    static func height(count: Int, layout: Layout, width: CGFloat) -> CGFloat {
        guard layout == .grid, width.isFinite else { return height }
        let cols = max(1, Int((width + 3) / 17))
        let rows = min(2, max(1, (count + cols - 1) / cols))
        return 3 + CGFloat(rows) * 5 + CGFloat(rows - 1) * 7 + 3
    }

    /// Where each dash goes in a row this wide (from the top of the dashes).
    static func frames(count n: Int, layout: Layout, width: CGFloat) -> [CGRect] {
        guard n > 0, width > 0, width.isFinite else { return [] }
        switch layout {
        case .talks(let columns):
            let c = CGFloat(max(1, columns))
            let most = max(48, (width - (c - 1) * 3) / c)
            let w = max(14, min(most, (width - CGFloat(n - 1) * 3) / CGFloat(n)))
            return (0..<n).map { CGRect(x: CGFloat($0) * (w + 3), y: 0, width: w, height: height) }
        case .fill:
            let w = max(14, (width - CGFloat(n - 1) * 3) / CGFloat(n))
            return (0..<n).map { CGRect(x: CGFloat($0) * (w + 3), y: 0, width: w, height: height) }
        case .grid:
            let cols = max(1, Int((width + 3) / 17))
            let w = (width - CGFloat(cols - 1) * 3) / CGFloat(cols)
            // only the first two rows show
            return (0..<min(n, cols * 2)).map { i in
                CGRect(x: CGFloat(i % cols) * (w + 3), y: 3 + CGFloat(i / cols) * 12, width: w, height: height)
            }
        }
    }

    private static let colors: [Color] = [Theme.field, Theme.tierMild, Theme.tierWarm, Theme.tierHot]

    private func draw(_ ctx: inout GraphicsContext, width: CGFloat) {
        let frames = Self.frames(count: dashes.count, layout: layout, width: width)
        let symbol: CGFloat = layout == .grid ? 11 : 13
        for (dash, f) in zip(dashes, frames) {
            let rect = f.offsetBy(dx: 0, dy: Self.bleed)
            let color = dash.starred ? Theme.star : Self.colors[min(Int(dash.tier), Self.colors.count - 1)]
            ctx.fill(Path(roundedRect: rect, cornerRadius: 2.5), with: .color(color))
            // An award winner's symbol and the star sit side by side; where the
            // dash is too narrow for both, the award is the one that stays.
            let both = dash.award != nil && dash.starred && f.width >= 32
            if let award = dash.award {
                let x = both ? rect.midX - 8 : rect.midX
                drawSymbol(&ctx, award == .best ? "trophy.fill" : "rosette",
                           color: award == .best ? Theme.gold : Theme.silver,
                           center: CGPoint(x: x, y: rect.midY), height: symbol)
            }
            if dash.starred && (dash.award == nil || both) {
                let x = both ? rect.midX + 8 : rect.midX
                drawSymbol(&ctx, "star.fill", color: Theme.star, center: CGPoint(x: x, y: rect.midY), height: symbol)
            }
        }
    }

    /// A symbol with a thin white edge, so it stays readable on a coloured dash.
    private func drawSymbol(_ ctx: inout GraphicsContext, _ name: String, color: Color, center: CGPoint,
                            height: CGFloat) {
        var image = ctx.resolve(Image(systemName: name))
        let natural = image.size
        guard natural.height > 0 else { return }
        let size = CGSize(width: height * natural.width / natural.height, height: height)
        let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                          width: size.width, height: size.height)
        image.shading = .color(.white)
        for (dx, dy) in [(-1.2, 0.0), (1.2, 0.0), (0.0, -1.2), (0.0, 1.2), (-0.9, -0.9), (0.9, -0.9), (-0.9, 0.9), (0.9, 0.9)] {
            ctx.draw(image, in: rect.offsetBy(dx: dx, dy: dy))
        }
        image.shading = .color(color)
        ctx.draw(image, in: rect)
    }
}

/// Gives the dashes their height for the width they get, and lets their
/// drawing reach a little past it (for the symbols) without taking room.
private struct DashFrame: SwiftUI.Layout {
    let count: Int
    let layout: DashCanvas.Layout
    let bleed: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // (a stack also asks how it would fit an endless width: one row, then)
        let width = proposal.width ?? 200
        let finite = width.isFinite ? width : 100_000
        return CGSize(width: width, height: DashCanvas.height(count: count, layout: layout, width: finite))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            view.place(at: CGPoint(x: bounds.minX, y: bounds.minY - bleed), anchor: .topLeading,
                       proposal: ProposedViewSize(width: bounds.width, height: bounds.height + 2 * bleed))
        }
    }
}
