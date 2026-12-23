import LinkPresentation
import SwiftUI

extension View {
    /// Puts a card for the first web link in `text` under this message text once its preview
    /// has loaded. Goes inside `onMessageLongPress`, which keeps a long press on the card
    /// from also opening the link.
    func linkPreview(for text: String) -> some View {
        modifier(LinkPreviewModifier(url: LinkPreviewRules.url(in: text)))
    }
}

private struct LinkPreviewModifier: ViewModifier {
    let url: URL?

    func body(content: Content) -> some View {
        if let url {
            let entry = LinkPreviewStore.shared.entry(for: url)
            VStack(alignment: .leading, spacing: 8) {
                content
                if let preview = entry.preview {
                    LinkPreviewCard(preview: preview, url: url)
                }
            }
            .task(id: url) { LinkPreviewStore.shared.load(entry) }
        } else {
            content
        }
    }
}

struct LinkPreviewCard: View {
    static let maxWidth: CGFloat = 280

    let preview: LinkPreview
    /// The address in the message, which is what a tap opens.
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        LinkCardView(preview: preview)
            .contentShape(Rectangle())
            .onTapGesture { openURL(url) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([preview.content.title, preview.content.url.host()].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(.isLink)
            .accessibilityAction { openURL(url) }
    }
}

/// Apple's link card, for looks only: its own touches would get in the way of the message menu.
private struct LinkCardView: UIViewRepresentable {
    let preview: LinkPreview

    final class Coordinator {
        var shown: LinkPreview?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> LPLinkView {
        context.coordinator.shown = preview
        let view = LPLinkView(metadata: preview.metadata)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: LPLinkView, context: Context) {
        guard context.coordinator.shown !== preview else { return }
        context.coordinator.shown = preview
        view.metadata = preview.metadata
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LPLinkView, context: Context) -> CGSize? {
        let width = min(proposal.width ?? LinkPreviewCard.maxWidth, LinkPreviewCard.maxWidth)
        guard width > 0 else { return .zero }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: min(size.width, width), height: size.height)
    }
}
