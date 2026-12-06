import SwiftUI
import UIKit

// A day's timetable on the week view (the site's _heatmap and its .heat CSS):
// time runs down, parallel sessions run across. A talk session is a column of
// cells, one per talk; posters, demos and other long sessions are a patch of
// little squares; every other session is one long stripe. About 2,800 cells
// on the screen, so each day is drawn as one Canvas, not a view per cell.

/// The timetable's sizes. On a phone a talk's cell is 8 points tall; in the
/// left-hand side of a wide screen a little taller, with larger times; and
/// taller still where that side is itself very wide (`.in-week` and the
/// `min-width: 1000px` rule in the site's CSS).
struct HeatMetrics: Equatable {
    /// the height of one talk's cell, and of a line of the time column
    var cell: CGFloat
    /// the space between two time blocks
    var blockGap: CGFloat
    /// the space between the time column and the timetable
    var colGap: CGFloat
    /// the size of the times
    var timeFont: CGFloat

    static func of(framed: Bool, width: CGFloat) -> HeatMetrics {
        if width >= 1000 { return HeatMetrics(cell: 12, blockGap: 12, colGap: 10, timeFont: 13) }
        return framed ? HeatMetrics(cell: 10, blockGap: 10, colGap: 6, timeFont: 12)
                      : HeatMetrics(cell: 8, blockGap: 8, colGap: 6, timeFont: 10)
    }

    /// A block is as tall as its time column: a cell and a 2-point gap per row.
    func height(_ block: HeatBlock) -> CGFloat {
        CGFloat(block.rows) * cell + CGFloat(max(0, block.rows - 1)) * 2
    }
    /// Where each block starts, from the top of the timetable.
    func tops(_ day: Day) -> [CGFloat] {
        var y: CGFloat = 0
        return day.heat.map { block in
            defer { y += height(block) + blockGap }
            return y
        }
    }
    func totalHeight(_ day: Day) -> CGFloat {
        day.heat.reduce(0) { $0 + height($1) } + CGFloat(max(0, day.heat.count - 1)) * blockGap
    }

    /// The time column is exactly as wide as the widest time on the day (the
    /// site's `max-content` grid column). Measured once per day and size.
    @MainActor
    func timeWidth(_ day: Day) -> CGFloat {
        let key = "\(day.date)/\(timeFont)"
        if let w = Self.widths[key] { return w }
        let font = UIFont.monospacedDigitSystemFont(ofSize: timeFont, weight: .bold)
        let w = day.heat.flatMap { [$0.startLabel, $0.endLabel] }
            .map { ($0 as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        Self.widths[key] = ceil(w)
        return ceil(w)
    }
    @MainActor private static var widths: [String: CGFloat] = [:]
}

/// What colour each cell of a day's timetable is, in drawing order (blocks,
/// then their columns, then each column's cells; a stripe is one cell).
enum HeatPaint {
    static let star: UInt8 = 4

    /// A cell takes its item's tier; a stripe its session's best item's. Anything
    /// starred is purple: a cell if its item is starred, a stripe if any of its
    /// items or the session itself is (paintStars on the site).
    @MainActor
    static func of(_ day: Day, user: UserStore) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(day.itemCount + day.heat.count * 30)
        for block in day.heat {
            for col in block.cols {
                if col.kind == .stripe {
                    let starred = user.isStarred(col.sid) || col.ids.contains { user.isStarred($0) }
                    out.append(starred ? star : UInt8(user.tier(score: user.bestScore(col.ids)).rawValue))
                } else {
                    for id in col.ids {
                        out.append(user.isStarred(id) ? star : UInt8(user.tier(id).rawValue))
                    }
                }
            }
        }
        return out
    }

    static let colors: [Color] = [Theme.tierLow, Theme.tierMild, Theme.tierWarm, Theme.tierHot, Theme.star]
}

/// One day's timetable, drawn in one go. It is redrawn only when what it shows
/// changes: the colours (scores, stars, cut-offs), the size, or, on today's
/// card, the minute of the Now bar. Scrolling never redraws it.
struct HeatCanvas: View, Equatable {
    let day: Day
    let paint: [UInt8]
    let metrics: HeatMetrics
    let timeWidth: CGFloat
    /// The clock's time, on today's card only.
    let now: WallTime?
    let onTapBlock: (HeatBlock?) -> Void

    static func == (a: HeatCanvas, b: HeatCanvas) -> Bool {
        a.day.date == b.day.date && a.paint == b.paint && a.metrics == b.metrics
            && a.timeWidth == b.timeWidth && a.now == b.now
    }

    /// Room above and below the timetable for what reaches past it: the Now
    /// bar after the last block, its pill.
    private static let bleed: CGFloat = 12

    var body: some View {
        let tops = metrics.tops(day)
        Canvas { ctx, size in draw(&ctx, size: size, tops: tops) }
            .environment(\.multilineTextAlignment, .center)
            .frame(height: metrics.totalHeight(day) + 2 * Self.bleed)
            .contentShape(Rectangle())
            .onTapGesture { p in
                let y = p.y - Self.bleed
                let hit = day.heat.indices.first { y >= tops[$0] && y <= tops[$0] + metrics.height(day.heat[$0]) }
                onTapBlock(hit.map { day.heat[$0] })
            }
            .padding(.vertical, -Self.bleed)
            .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, tops: [CGFloat]) {
        let x0 = timeWidth + metrics.colGap
        let width = max(0, size.width - x0)
        var shapes = Array(repeating: Path(), count: HeatPaint.colors.count)
        var next = 0
        func add(_ rect: CGRect, radius: CGFloat) {
            let code = next < paint.count ? Int(paint[next]) : 0
            next += 1
            shapes[min(code, shapes.count - 1)].addRoundedRect(
                in: rect, cornerSize: CGSize(width: radius, height: radius), style: .circular)
        }

        for (b, block) in day.heat.enumerated() {
            let y = Self.bleed + tops[b]
            let h = metrics.height(block)
            for (col, frame) in zip(block.cols, Self.columnFrames(block, x: x0, width: width)) {
                switch col.kind {
                case .talks:
                    for k in col.ids.indices {
                        add(CGRect(x: frame.x, y: y + CGFloat(k) * (metrics.cell + 2), width: frame.w,
                                   height: metrics.cell), radius: 1.5)
                    }
                case .stripe:
                    add(CGRect(x: frame.x, y: y, width: frame.w, height: h), radius: 1.5)
                case .tiles:
                    // filled top to bottom, then across
                    let rows = max(1, col.rows ?? 13)
                    let gap = CGFloat(col.gap ?? 1)
                    let cols = max(1, (col.ids.count + rows - 1) / rows)
                    let th = (h - CGFloat(rows - 1) * gap) / CGFloat(rows)
                    let tw = (frame.w - CGFloat(cols - 1) * gap) / CGFloat(cols)
                    for k in col.ids.indices {
                        add(CGRect(x: frame.x + CGFloat(k / rows) * (tw + gap),
                                   y: y + CGFloat(k % rows) * (th + gap), width: max(0, tw), height: max(0, th)),
                            radius: 1)
                    }
                }
            }
        }
        for (code, path) in shapes.enumerated() where !path.isEmpty {
            ctx.fill(path, with: .color(HeatPaint.colors[code]))
        }

        for (b, block) in day.heat.enumerated() {
            let y = Self.bleed + tops[b]
            drawTimes(&ctx, block, y: y)
        }
        if let now { drawNow(&ctx, now: now, tops: tops, x: x0, width: width) }
        // The names go over the Now bar, as on the site (z-index 3 over 2).
        for (b, block) in day.heat.enumerated() {
            drawLabel(&ctx, block.label, x: x0, y: Self.bleed + tops[b], width: width, height: metrics.height(block))
        }
    }

    /// The columns of a block side by side, sharing the width with 2-point
    /// gaps; a patch of squares takes its own share (`flex-grow`) and stands 4
    /// points apart from the column before it.
    static func columnFrames(_ block: HeatBlock, x: CGFloat, width: CGFloat) -> [(x: CGFloat, w: CGFloat)] {
        let cols = block.cols
        guard !cols.isEmpty else { return [] }
        let margins = cols.indices.map { $0 > 0 && cols[$0].kind == .tiles ? CGFloat(4) : 0 }
        let grows = cols.map { $0.kind == .tiles ? CGFloat($0.grow ?? 1) : 1 }
        let free = max(0, width - CGFloat(cols.count - 1) * 2 - margins.reduce(0, +))
        let total = grows.reduce(0, +)
        var cursor = x
        return cols.indices.map { i in
            if i > 0 { cursor += 2 }
            cursor += margins[i]
            let w = total > 0 ? free * grows[i] / total : 0
            defer { cursor += w }
            return (cursor, w)
        }
    }

    /// When the block starts beside its first row, and ends beside its last.
    private func drawTimes(_ ctx: inout GraphicsContext, _ block: HeatBlock, y: CGFloat) {
        func label(_ s: String, row: Int) {
            guard !s.isEmpty else { return }
            let text = Text(s).font(.system(size: metrics.timeFont, weight: .bold)).monospacedDigit()
                .foregroundColor(Theme.text)
            ctx.draw(text, at: CGPoint(x: timeWidth, y: y + CGFloat(row) * (metrics.cell + 2) + metrics.cell / 2),
                     anchor: .trailing)
        }
        label(block.startLabel, row: 0)
        if block.rows > 1 { label(block.endLabel, row: block.rows - 1) }
    }

    /// The block's name, faint, on a translucent pill in its middle; a long
    /// name wraps onto a second line.
    private func drawLabel(_ ctx: inout GraphicsContext, _ name: String, x: CGFloat, y: CGFloat,
                           width: CGFloat, height: CGFloat) {
        guard !name.isEmpty else { return }
        let text = ctx.resolve(Text(name.uppercased()).font(.system(size: 19, weight: .bold)).tracking(0.76)
            .foregroundColor(Color(red: 60 / 255, green: 60 / 255, blue: 67 / 255, opacity: 0.72)))
        let inner = text.measure(in: CGSize(width: max(0, width * 0.96 - 28), height: max(0, height - 8)))
        let pill = CGRect(x: x + (width - inner.width - 28) / 2, y: y + (height - min(height, inner.height + 8)) / 2,
                          width: inner.width + 28, height: min(height, inner.height + 8))
        ctx.fill(Path(roundedRect: pill, cornerRadius: 14), with: .color(.white.opacity(0.78)))
        ctx.draw(text, in: pill.insetBy(dx: 14, dy: 4))
    }

    /// A light red bar across the timetable at the clock's time (showClock on
    /// the site): inside the block that is on or comes next, in the gap above a
    /// block that has not begun, after the last block once the day is over.
    private func drawNow(_ ctx: inout GraphicsContext, now: WallTime, tops: [CGFloat], x: CGFloat, width: CGFloat) {
        guard let y = Self.nowY(day, now: now, metrics: metrics, tops: tops) else { return }
        let yy = Self.bleed + y
        let bar = CGRect(x: x, y: yy - 1.5, width: width, height: 3)
        ctx.fill(Path(roundedRect: bar.insetBy(dx: -1, dy: -1), cornerRadius: 3), with: .color(.white.opacity(0.9)))
        ctx.fill(Path(roundedRect: bar, cornerRadius: 2), with: .color(Theme.nowLight))

        let label = ctx.resolve(Text("NOW").font(.system(size: 9, weight: .bold)).tracking(0.45)
            .foregroundColor(Color(hex: 0xe8234e)))
        let size = label.measure(in: CGSize(width: 100, height: 20))
        let pill = CGRect(x: x, y: yy - 7, width: size.width + 12, height: 14)
        let shape = Path(roundedRect: pill, cornerRadius: 7)
        ctx.fill(shape, with: .color(.white))
        ctx.stroke(Path(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 6.5), with: .color(Theme.nowLight),
                   lineWidth: 1)
        ctx.draw(label, at: CGPoint(x: pill.midX, y: pill.midY), anchor: .center)
    }

    /// Where the Now bar goes, from the top of the timetable; nil if the day has no blocks.
    static func nowY(_ day: Day, now: WallTime, metrics: HeatMetrics, tops: [CGFloat]) -> CGFloat? {
        guard !day.heat.isEmpty else { return nil }
        let m = now.minutes
        let b = day.heat.indices.first { day.heat[$0].end.minutes > m } ?? day.heat.count - 1
        let block = day.heat[b]
        let start = block.start.minutes, end = block.end.minutes
        let h = metrics.height(block)
        if m < start { return tops[b] - metrics.blockGap / 2 }
        if m >= end { return tops[b] + h + metrics.blockGap / 2 }
        return tops[b] + CGFloat(m - start) / CGFloat(end - start) * h
    }
}
