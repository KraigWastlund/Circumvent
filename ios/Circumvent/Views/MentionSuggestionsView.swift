import SwiftUI

/// People to mention, above the message box while an @ is being typed.
struct MentionSuggestionsView: View {
    let people: [MentionCandidate]
    let onPick: (MentionCandidate) -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.threadSurface) private var surface
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44

    /// The half row shows that there is more to scroll to.
    private var visibleRows: CGFloat {
        min(CGFloat(people.count), verticalSizeClass == .compact ? 1.5 : 3.5)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(people) { person in
                    Button {
                        onPick(person)
                    } label: {
                        HStack(spacing: 10) {
                            AvatarView(
                                name: person.name,
                                colorHex: person.colorHex,
                                photoURL: person.photoURL,
                                size: 28
                            )
                            .accessibilityHidden(true)
                            Text(verbatim: person.name)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mention \(person.name)")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: rowHeight * visibleRows)
        .background {
            if surface == .photo { ThreadPanelBackground(cornerRadius: 0) }
        }
        .overlay(alignment: .top) { Divider() }
    }
}
