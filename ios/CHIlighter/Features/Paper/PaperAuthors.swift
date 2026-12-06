import SwiftUI

/// A paper's authors on its page. Names run together, each a link to the
/// author's page; "Affiliations" puts one author on each line with their
/// institutions beside the name, one under the other, each a link to that
/// institution's page. Until the program's details have arrived there are
/// only the plain names, as on the website without its full data.
struct PaperAuthors: View {
    let item: Item
    /// The authors with their affiliations: nil until the details are there.
    let people: [Person]?
    @Binding var showsAffiliations: Bool

    @Environment(Router.self) private var router

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let people, !people.isEmpty {
                if showsAffiliations { stacked(people) } else { running(people) }
                if people.contains(where: { !$0.insts.isEmpty }) { toggle }
            } else if !item.authors.isEmpty {
                plain
            }
        }
    }

    /// Names with commas between them, wrapped between names, never inside one.
    private func running(_ people: [Person]) -> some View {
        NameFlow(spacing: 5, lineSpacing: 1) {
            ForEach(Array(people.enumerated()), id: \.offset) { i, p in
                HStack(spacing: 0) {
                    Button { router.open(.author(p.id)) } label: {
                        Text(p.name).foregroundStyle(Theme.blue)
                    }
                    .buttonStyle(.plain)
                    if i < people.count - 1 { Text(",").foregroundStyle(Theme.secondary).accessibilityHidden(true) }
                }
                .font(.system(size: 13))
                .padding(.vertical, 1.35)
            }
        }
    }

    private func stacked(_ people: [Person]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(people.enumerated()), id: \.offset) { _, p in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Button { router.open(.author(p.id)) } label: {
                        Text(p.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    if !p.insts.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(p.insts, id: \.self) { inst in
                                Button { router.open(.affiliation(inst)) } label: {
                                    Text(inst)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.faint)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                        .padding(.vertical, 1.2)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.vertical, 1.35)
            }
        }
    }

    private var toggle: some View {
        Button { showsAffiliations.toggle() } label: {
            HStack(spacing: 4) {
                Text("Affiliations")
                Text("›").font(.system(size: 14))
                    .rotationEffect(.degrees(showsAffiliations ? 90 : 0))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.faint)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityValue(showsAffiliations ? "Shown" : "Hidden")
    }

    /// Without the details: the names, not links.
    private var plain: some View {
        NameFlow(spacing: 5, lineSpacing: 1) {
            ForEach(Array(item.authors.enumerated()), id: \.offset) { i, name in
                HStack(spacing: 0) {
                    Text(name).foregroundStyle(Theme.text2)
                    if i < item.authors.count - 1 { Text(",").foregroundStyle(Theme.secondary) }
                }
                .font(.system(size: 13))
                .padding(.vertical, 1.35)
            }
        }
    }
}

/// Lays its views out left to right, starting a new line where the next one
/// does not fit (the website's flex-wrap).
struct NameFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = arrange(subviews, width: width)
        let height = lines.reduce(0) { $0 + $1.height } + lineSpacing * CGFloat(max(0, lines.count - 1))
        let used = lines.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for (index, size) in line.items {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for (i, view) in subviews.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            let x = line.items.isEmpty ? 0 : line.width + spacing
            if !line.items.isEmpty && x + size.width > width {
                lines.append(line)
                line = Line()
            }
            line.width = (line.items.isEmpty ? 0 : line.width + spacing) + size.width
            line.height = max(line.height, size.height)
            line.items.append((i, size))
        }
        if !line.items.isEmpty { lines.append(line) }
        return lines
    }
}
