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

/// Drawn here rather than with Apple's `LPLinkView`, which can stay on its loading spinner
/// although it was given the title and picture.
struct LinkPreviewCard: View {
    static let maxWidth: CGFloat = 280

    let preview: LinkPreview
    /// The address in the message, which is what a tap opens.
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if let image = preview.image, !preview.content.imageIsIcon {
                Color.clear
                    .aspectRatio(Self.pictureRatio(image.size), contentMode: .fit)
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
            }
            HStack(spacing: 10) {
                if let image = preview.image, preview.content.imageIsIcon {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 32, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let title = preview.content.title {
                        Text(verbatim: title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(2)
                    }
                    Text(verbatim: preview.siteName)
                        .font(.caption)
                        .foregroundStyle(Color.smallPrint)
                        .lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        // Its own colors, whatever the bubble around it looks like.
        .foregroundStyle(Color(.label))
        .background(Color(.tertiarySystemFill))
        .background(Color(.systemBackground))
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5) }
        .contentShape(shape)
        .onTapGesture { openURL(url) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([preview.content.title, preview.siteName].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isLink)
        .accessibilityAction { openURL(url) }
    }

    /// Very tall or wide pictures are cropped.
    static func pictureRatio(_ size: CGSize) -> CGFloat {
        guard size.width > 0, size.height > 0 else { return 1.9 }
        return min(max(size.width / size.height, 1), 3)
    }
}
