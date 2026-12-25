import SwiftUI

/// People to mention, in a row above the message box while a name is being typed.
struct MentionSuggestionsView: View {
    let people: [MentionCandidate]
    let onPick: (MentionCandidate) -> Void

    @Environment(\.threadSurface) private var surface
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 44

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(people) { person in
                    Button {
                        onPick(person)
                    } label: {
                        HStack(spacing: 6) {
                            AvatarView(
                                name: person.name,
                                colorHex: person.colorHex,
                                photoURL: person.photoURL,
                                size: 28
                            )
                            .accessibilityHidden(true)
                            Text(verbatim: person.name)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mention \(person.name)")
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: rowHeight)
        .background {
            if surface == .photo { ThreadPanelBackground(cornerRadius: 0) }
        }
        .overlay(alignment: .top) { Divider() }
    }
}
