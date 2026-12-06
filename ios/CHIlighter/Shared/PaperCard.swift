import SwiftUI

/// One paper's card: a coloured bar at the left with its score and its star,
/// then its time, title and authors, then its first page. Tapping the bar
/// stars or unstars the paper; tapping anywhere else opens it.
///
///     PaperCard(item: item, entry: entry)          // in its session: shows the talk's time
///     PaperCard(item: item, showsSession: true)    // anywhere else: "Wed 11:15 · Session name"
struct PaperCard: View {
    let item: Item
    /// The item's place in the session being shown (its time there).
    var entry: SessionEntry? = nil
    /// Show the day, the time and the session's name in place of the talk's time.
    var showsSession = false

    @Environment(Program.self) private var program
    @Environment(UserStore.self) private var user
    @Environment(Router.self) private var router

    var body: some View {
        let starred = user.isStarred(item.id)
        let tier = user.tier(item.id)
        HStack(alignment: .top, spacing: 0) {
            ScoreBar(score: user.hasScores ? user.scoreText(item.id) : nil, tier: tier, starred: starred) {
                user.toggleStar(item.id)
            }
            Button { router.open(.item(item.id)) } label: {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        meta
                        Text(item.title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineSpacing(1.5)
                            .padding(.top, 3)
                        if !item.authors.isEmpty {
                            Text(item.authorLine)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.secondary)
                                .lineSpacing(1.5)
                                .padding(.top, 4)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if item.hasThumb {
                        Thumbnail(name: item.thumb)
                            .aspectRatio(17.0 / 22.0, contentMode: .fit)
                            .frame(width: 84)
                            .overlay { Rectangle().strokeBorder(.black.opacity(0.08), lineWidth: 1) }
                            .overlay(alignment: .topTrailing) {
                                if let award = item.award { AwardBadge(award: award).offset(x: 7, y: -7) }
                            }
                            .padding(.init(top: 9, leading: 0, bottom: 9, trailing: 10))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(CardPress())
        }
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay { if let award = item.award { AwardRim(award: award, seed: item.id) } }
        // (the card's shadow, or an award winner's glow, is cast by a shape behind
        // the card: on the card itself it would be cast by its text as well, and
        // drawn again for every frame of the border's turn)
        .background {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Theme.card)
                .shadow(color: item.award.map { AwardRim.glow($0) } ?? .black.opacity(0.05),
                        radius: item.award == nil ? 1 : 6, x: 0, y: item.award == nil ? 1 : 0)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var meta: some View {
        let time = timeText
        if !time.isEmpty || item.award != nil {
            // (time and award on one line where they fit, the award under the time where they do not)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { metaParts(time) }
                VStack(alignment: .leading, spacing: 2) { metaParts(time) }
            }
            .font(.system(size: 11, weight: .semibold))
        }
    }

    @ViewBuilder private func metaParts(_ time: String) -> some View {
        if !time.isEmpty {
            Text(time).foregroundStyle(Theme.blue).monospacedDigit().lineLimit(2)
        }
        if let award = item.award {
            Text(award.label).foregroundStyle(award == .best ? Theme.goldText : Theme.secondary).lineLimit(1)
        }
    }

    private var timeText: String {
        if showsSession, let sess = program.session(of: item) {
            return "\((item.start ?? sess.start).dayAndTime) · \(sess.name)"
        }
        if let entry { return entry.timeText }
        return ""
    }
}

/// The coloured bar at the left of a paper's card and of its own page: the
/// score out of ten, and under it the star. The whole bar is the star's button.
struct ScoreBar: View {
    /// "7.3", or nil when there are no scores yet (the bar then holds just the star).
    let score: String?
    let tier: Tier
    let starred: Bool
    var width: CGFloat = 44
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            VStack(spacing: 7) {
                if let score {
                    Text(score).font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(tier.ink)
                }
                StarMark(on: starred, ink: tier.ink)
                Spacer(minLength: 0)
            }
            .padding(.top, 10)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(tier.color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: starred)
        .accessibilityLabel(starred ? "Starred" : "Star this paper")
        .accessibilityValue(score.map { "Score \($0) out of 10" } ?? "")
        .accessibilityAddTraits(starred ? .isSelected : [])
    }
}

/// A star: an outline in the bar's text colour, or, starred, solid purple with
/// a white edge so that it shows on every score colour.
struct StarMark: View {
    let on: Bool
    var ink: Color = Theme.text
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            if on {
                Image(systemName: "star.fill").foregroundStyle(Theme.star)
                Image(systemName: "star").foregroundStyle(.white)
            } else {
                Image(systemName: "star").foregroundStyle(ink.opacity(0.45))
            }
        }
        .font(.system(size: size, weight: .regular))
    }
}

/// A pressed card goes a shade darker, as a tapped one does on the website.
struct CardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? Color(hex: 0xfafafa) : Theme.card)
    }
}

/// An award winner's border: polished metal, gold for best paper and silver
/// for honorable mention, with two highlights that drift round the card once
/// in fifteen seconds. Each card starts at a place of its own, so that several
/// winners on one screen do not glint together.
struct AwardRim: View {
    let award: Award
    let seed: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turned = false

    static func glow(_ award: Award) -> Color {
        award == .best ? Color(.sRGB, red: 1, green: 196 / 255, blue: 20 / 255, opacity: 0.55)
                       : Color(.sRGB, red: 160 / 255, green: 170 / 255, blue: 192 / 255, opacity: 0.6)
    }

    private var metal: [Color] {
        award == .best ? [Color(hex: 0x7a4e00), Color(hex: 0xc8930a), Color(hex: 0xffd23a), Color(hex: 0xfff3b0)]
                       : [Color(hex: 0x4f5564), Color(hex: 0x8f96a6), Color(hex: 0xcfd4de), Color(hex: 0xf4f6fa)]
    }

    var body: some View {
        let m = metal
        let stops: [Gradient.Stop] = [
            .init(color: m[0], location: 0), .init(color: m[1], location: 0.08), .init(color: m[2], location: 0.16),
            .init(color: m[3], location: 0.21), .init(color: .white, location: 0.24), .init(color: m[3], location: 0.27),
            .init(color: m[2], location: 0.33), .init(color: m[1], location: 0.42), .init(color: m[0], location: 0.50),
            .init(color: m[1], location: 0.58), .init(color: m[2], location: 0.66), .init(color: m[3], location: 0.71),
            .init(color: .white, location: 0.74), .init(color: m[3], location: 0.77), .init(color: m[2], location: 0.83),
            .init(color: m[1], location: 0.92), .init(color: m[0], location: 1),
        ]
        // (where on its way round this card starts: the website's --rim)
        let start = Double(seed * 7919 % 1500) / 1500 * 360
        GeometryReader { geo in
            let side = hypot(geo.size.width, geo.size.height)
            AngularGradient(gradient: Gradient(stops: stops), center: .center, angle: .degrees(-90))
                .frame(width: side, height: side)
                .rotationEffect(.degrees(start + (turned ? 360 : 0)))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .mask { RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(lineWidth: 3) }
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion, !turned else { return }
            withAnimation(.linear(duration: 15).repeatForever(autoreverses: false)) { turned = true }
        }
        .accessibilityHidden(true)
    }
}
