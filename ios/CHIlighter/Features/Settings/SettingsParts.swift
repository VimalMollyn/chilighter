import SwiftUI

// The pieces Settings and the introduction share: the card the page is made
// of, its heading, input boxes, status lines, and the two cards that are the
// introduction's steps two and three ("find yourself" and "keywords").

extension View {
    /// A Settings card (.set-card): white, 14 points in. (The shadow is the
    /// white shape's own: on the whole card it would fall under every box and button in it.)
    func settingsCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
            }
    }
}

/// A card's heading (.set-card h3): small capitals.
struct CardHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 13, weight: .semibold))
            .kerning(0.52)
            .foregroundStyle(Theme.text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A heading inside a folded card (.fold-title).
struct FoldTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text2)
    }
}

/// The blue text button (.who-clear): Remove, Clear all, Reset, Cancel.
struct LinkButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 14)).foregroundStyle(Theme.blue).padding(.horizontal, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The line under a box (.set-status): grey, or red for an error. Takes no room when empty.
struct StatusLine: View {
    let status: SettingsModel.Status
    var top: CGFloat = 8
    var body: some View {
        if !status.text.isEmpty {
            Text(status.text)
                .font(.system(size: 13))
                .foregroundStyle(status.error ? Theme.red : Theme.faint)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, top)
        }
    }
}

/// A grey input box (.set-form input), with the blue ring while typing in it.
struct InputBox: View {
    let placeholder: String
    @Binding var text: String
    var capitalization: TextInputAutocapitalization = .never
    var submitLabel: SubmitLabel = .done
    var keyboard: UIKeyboardType = .default
    var accessibility: String
    var onSubmit: () -> Void = {}
    var focus: FocusState<Bool>.Binding

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Theme.faint))
            .font(.system(size: 16))
            .foregroundStyle(Theme.text)
            .textInputAutocapitalization(capitalization)
            .autocorrectionDisabled()
            .keyboardType(keyboard)
            .submitLabel(submitLabel)
            .focused(focus)
            .onSubmit(onSubmit)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Theme.chip, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.blue.opacity(0.35), lineWidth: 2)
                    .opacity(focus.wrappedValue ? 1 : 0)
            }
            .accessibilityLabel(accessibility)
    }
}

/// A filled button (.set-btn): blue, white text.
struct FilledButton: View {
    let title: String
    var wide = false
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(maxWidth: wide ? .infinity : nil)
                .frame(height: 40)
                .background(Theme.blue, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .opacity(disabled ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// Things side by side, onto the next line when the row is full (.kw-list).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews) {
            var x = bounds.minX
            for i in row.items {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: bounds.minY + row.y + (row.height - size.height) / 2),
                                  proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private struct Row { var items: [Int] = []; var y: CGFloat = 0; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if !row.items.isEmpty && row.width + spacing + size.width > width {
                rows.append(row)
                row = Row(y: row.y + row.height + spacing)
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(i)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: - Find yourself

/// Who you are: the person picked (with Remove), the name search with its
/// results, and the ORCID box. Settings shows the ORCID box always; the
/// introduction only after "Use my ORCID iD instead".
struct FindYourselfCard: View {
    @Bindable var model: SettingsModel
    var onboarding = false
    @FocusState private var whoFocus: Bool
    @FocusState private var orcidFocus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let author = model.profile.author {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(author.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        if !author.sub.isEmpty {
                            Text(author.sub).font(.system(size: 12)).foregroundStyle(Theme.faint)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    LinkButton("Remove") { model.removePicked() }.padding(.vertical, 6)
                }
                .padding(.bottom, 10)
            }
            sublabel("Search your name")
            InputBox(placeholder: "Search your full academic name",
                     text: Binding(get: { model.whoQuery }, set: { model.typeWho($0) }),
                     capitalization: .words, submitLabel: .search,
                     accessibility: "Search for yourself by name",
                     onSubmit: { model.submitWho() }, focus: $whoFocus)
            StatusLine(status: model.whoStatus)
            if !model.results.isEmpty || model.widerOffered { results.padding(.top, 4) }
            if !onboarding || model.orcidOpen {
                sublabel("Or enter your ORCID iD").padding(.top, 16)
                InputBox(placeholder: "0000-0000-0000-0000",
                         text: Binding(get: { model.orcidQuery }, set: { model.typeOrcid($0) }),
                         keyboard: .numbersAndPunctuation, accessibility: "Your ORCID iD",
                         onSubmit: { model.lookupOrcid(complain: true) }, focus: $orcidFocus)
                StatusLine(status: model.orcidStatus)
            }
        }
        .settingsCard()
        .onChange(of: model.orcidOpen) { _, open in if open { orcidFocus = true } }
    }

    private func sublabel(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text2).padding(.bottom, 6)
    }

    private var results: some View {
        let list = model.results
        let shown = model.whoOpen ? list : Array(list.prefix(SettingsModel.shown))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { i, a in
                Button { model.pick(a) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        (Text(a.name).fontWeight(.semibold)
                         + Text(a.aff.isEmpty ? "" : " (\(a.aff))").foregroundColor(Theme.secondary))
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.text)
                        Text(a.sub).font(.system(size: 12)).foregroundStyle(Theme.faint)
                    }
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 2)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) { if i > 0 { Theme.hairline.frame(height: 1) } }
            }
            if !model.whoOpen && list.count > SettingsModel.shown {
                moreRow("Show \(list.count - SettingsModel.shown) more", first: shown.isEmpty) { model.whoOpen = true }
            }
            if model.widerOffered {
                moreRow(model.widerBusy ? "Searching…" : "Not listed? Search every field for this name",
                        first: list.isEmpty) { model.searchEveryField() }
                    .disabled(model.widerBusy)
            }
        }
    }

    private func moreRow(_ title: String, first: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14))
                .foregroundStyle(Theme.blue)
                .padding(.init(top: 11, leading: 2, bottom: 5, trailing: 2))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { if !first { Theme.hairline.frame(height: 1) } }
    }
}

// MARK: - Keywords

/// The keywords: a chip each with the number of papers it matches (grey when
/// none), Clear all, the add box (commas add several), and how many papers
/// are highlighted.
struct KeywordsCard: View {
    @Bindable var model: SettingsModel
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                CardHeading("Keywords")
                Spacer()
                if !model.profile.keywords.isEmpty {
                    LinkButton("Clear all") { model.clearKeywords() }
                }
            }
            .padding(.bottom, 10)
            if !model.profile.keywords.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(Array(model.profile.keywords.enumerated()), id: \.offset) { i, kw in
                        chip(kw, i)
                    }
                }
                .padding(.bottom, 10)
            }
            HStack(spacing: 8) {
                InputBox(placeholder: "Add keyword, author, affiliation…", text: $model.kwInput,
                         accessibility: "Add a keyword, an author's name, an affiliation or other paper details",
                         onSubmit: { model.addKeywords() }, focus: $focus)
                FilledButton(title: "Add") { model.addKeywords() }
            }
            StatusLine(status: .init(text: model.kwCount))
        }
        .settingsCard()
    }

    private func chip(_ kw: Keyword, _ i: Int) -> some View {
        let n = model.counts.flatMap { i < $0.count ? $0[i] : nil }
        let none = n == 0
        return HStack(spacing: 2) {
            Text(kw.k).font(.system(size: 14, weight: .medium)).lineLimit(1)
            if let n {
                Text("\(n)").font(.system(size: 11, weight: .semibold)).opacity(0.6).padding(.leading, 5)
            }
            Button { model.removeKeyword(at: i) } label: {
                Text("×").font(.system(size: 17)).frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(0.6)
            .accessibilityLabel("Remove " + kw.k)
        }
        .foregroundStyle(none ? Theme.faint : Color(hex: 0x0058b0))
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(none ? Theme.chip : Theme.blue.opacity(0.1), in: Capsule())
    }
}

// MARK: - The relevance scale

/// The four colours a score can take, with the score at each edge written
/// under it; the widths and numbers follow the cut-offs (`tiers`, 0-100).
/// `gap`: 2 points between the colours (Settings' scale), 0 on the slider.
struct ScaleBars: View {
    let tiers: [Int]
    var gap: CGFloat = 2
    var height: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let edges = [0] + tiers + [100]
            let widths = (0..<4).map { edges[$0 + 1] - edges[$0] }
            let visible = widths.filter { $0 > 0 }.count
            let room = geo.size.width - gap * CGFloat(max(0, visible - 1))
            HStack(spacing: gap) {
                ForEach(0..<4, id: \.self) { i in
                    if widths[i] > 0 {
                        // (the rounded ends belong to grey and red, even when they are hidden)
                        UnevenRoundedRectangle(topLeadingRadius: i == 0 ? 7 : 0, bottomLeadingRadius: i == 0 ? 7 : 0,
                                               bottomTrailingRadius: i == 3 ? 7 : 0, topTrailingRadius: i == 3 ? 7 : 0)
                            .fill(Tier(rawValue: i)!.color)
                            .frame(width: room * CGFloat(widths[i]) / 100)
                    }
                }
            }
        }
        .frame(height: height)
    }
}

/// The numbers under the scale: 0, each cut-off, 10. A cut-off on another or on
/// an end shows one number; the fixed 0 and 10 step aside for a cut-off too close.
struct ScaleTicks: View {
    let tiers: [Int]

    var body: some View {
        GeometryReader { geo in
            let edges = [0] + tiers
            let shownAt = (0..<3).map { i in !(tiers[i] == edges[i] || tiers[i] == 0 || tiers[i] == 100) }
            let shown = (0..<3).filter { shownAt[$0] }.map { tiers[$0] }
            ZStack(alignment: .topLeading) {
                tick("0").opacity(shown.contains { $0 < 8 } ? 0 : 1)
                ForEach(0..<3, id: \.self) { i in
                    tick(String(tiers[i] / 10))
                        .fixedSize()
                        .position(x: geo.size.width * CGFloat(tiers[i]) / 100, y: 7.5)
                        .opacity(shownAt[i] ? 1 : 0)
                }
                tick("10").frame(maxWidth: .infinity, alignment: .trailing).opacity(shown.contains { $0 > 92 } ? 0 : 1)
            }
        }
        .frame(height: 15)
    }

    private func tick(_ s: String) -> some View {
        Text(s).font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text)
    }
}

/// The relevance scale card.
struct RelevanceScaleCard: View {
    @Environment(UserStore.self) private var user
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeading("Relevance scale").padding(.bottom, 10)
            VStack(spacing: 5) {
                ScaleBars(tiers: user.tiers)
                ScaleTicks(tiers: user.tiers)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel("Relevance scale from 0 to 10: grey below 1, yellow from 1 to 4, orange from 4 to 7, red from 7 to 10")
        }
        .settingsCard()
    }
}
