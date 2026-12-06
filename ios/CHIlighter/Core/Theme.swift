import SwiftUI

/// The website's colours and a few of its measures, so the app looks like it.
/// (The site has one appearance, a light one; so has the app.)
enum Theme {
    /// the page behind the cards (#f5f5f7)
    static let page = Color(hex: 0xf5f5f7)
    /// cards
    static let card = Color.white
    /// main text (#1d1d1f)
    static let text = Color(hex: 0x1d1d1f)
    /// text a step down: abstracts, author names (#3a3a3c)
    static let text2 = Color(hex: 0x3a3a3c)
    /// secondary text: authors on a card, rooms (#6e6e73)
    static let secondary = Color(hex: 0x6e6e73)
    /// faint text: notes, counts (#86868b)
    static let faint = Color(hex: 0x86868b)
    /// fainter still: the simulated-time note, separators' dots (#aeaeb2)
    static let fainter = Color(hex: 0xaeaeb2)
    /// chevrons (#c7c7cc)
    static let chevron = Color(hex: 0xc7c7cc)
    /// links, times, the accent (#0071e3)
    static let blue = Color(hex: 0x0071e3)
    /// anything starred (#af52de)
    static let star = Color(hex: 0xaf52de)
    /// errors and the reset button (#d70015)
    static let red = Color(hex: 0xd70015)
    /// the Now line and bar (#ff375f, and the lighter #ff8a9c for the bar on the timetable)
    static let now = Color(hex: 0xff375f)
    static let nowLight = Color(hex: 0xff8a9c)
    /// chips, input boxes, a picture's background while it loads (#f0f0f2)
    static let chip = Color(hex: 0xf0f0f2)
    /// the filter box in the bottom bar, an empty dash in the Day view (#e5e5e7)
    static let field = Color(hex: 0xe5e5e7)
    /// lines under bars (#e5e5e5) and inside cards (#f0f0f2)
    static let line = Color(hex: 0xe5e5e5)
    static let hairline = Color(hex: 0xf0f0f2)
    /// the rule beside a time heading in the Day view (#d9d9de)
    static let rule = Color(hex: 0xd9d9de)

    // Score colours: no match, some, good, strong.
    static let tierLow = Color(hex: 0xebedf0)
    static let tierMild = Color(hex: 0xffe08a)
    static let tierWarm = Color(hex: 0xff9f0a)
    static let tierHot = Color(hex: 0xff375f)

    // Award colours: gold for best paper, silver for honourable mention.
    static let gold = Color(hex: 0xe0a800)
    static let silver = Color(hex: 0x9a9aa1)
    /// the award's name in words on a card (#9a6c00 gold, #6e6e73 silver)
    static let goldText = Color(hex: 0x9a6c00)

    /// Space at the sides of every page, and between cards.
    static let pageMargin: CGFloat = 10
    static let cardGap: CGFloat = 8
    static let cardRadius: CGFloat = 12
}

extension Tier {
    /// The colour of a cell, a dash or a card's left bar.
    var color: Color {
        switch self {
        case .low: Theme.tierLow
        case .mild: Theme.tierMild
        case .warm: Theme.tierWarm
        case .hot: Theme.tierHot
        }
    }
    /// Text on that colour: black on the light ones, white on red.
    var ink: Color { self == .hot ? .white : Theme.text }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255, opacity: opacity)
    }
}

extension View {
    /// A white card with the site's corner and faint shadow. (The shadow is the
    /// card's shape's alone: a shadow put on the view itself would also be cast
    /// by every line of text in it.)
    func card(radius: CGFloat = Theme.cardRadius) -> some View {
        background {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.card)
                .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
        }
    }
}
