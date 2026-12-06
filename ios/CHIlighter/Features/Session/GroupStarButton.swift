import SwiftUI

/// The star at the top right of a session, an author or an affiliation: it
/// stars or unstars the group and every paper listed under it (the website's
/// .sess-star). Grey outline, or purple and filled once starred.
struct GroupStarButton: View {
    /// "Session" or "All papers", under the star.
    let label: String
    /// What VoiceOver says: "Star this session", ...
    let accessibilityText: String
    /// The key the group is starred under, and the items it covers.
    let key: String
    let members: [Int]

    @Environment(UserStore.self) private var user

    var body: some View {
        let on = user.isStarred(key)
        Button { user.toggleStar(group: key, members: members) } label: {
            VStack(spacing: 2) {
                Image(systemName: on ? "star.fill" : "star")
                    .font(.system(size: 22, weight: .medium))
                    .frame(width: 24, height: 24)
                Text(label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(on ? Theme.star : Theme.faint)
            .padding(.init(top: 7, leading: 8, bottom: 6, trailing: 8))
            .frame(minWidth: 58)
        }
        .buttonStyle(GroupStarPress())
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// White, and a shade of grey while pressed, as on the website.
private struct GroupStarPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.chip : Theme.card,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 1, x: 0, y: 1)
    }
}

/// What an empty page says under the top bar: "No such session.", "Nothing is
/// listed for this session." (the website's .app-subtitle).
struct PageNote: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Theme.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
