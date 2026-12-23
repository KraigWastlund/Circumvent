import SwiftUI

/// The quoted original: a bar in its sender's profile color, their name, and one or two lines
/// or a small photo. Used in replies in every thread style and above the message box.
struct ReplyQuoteContent: View {
    let quote: ReplyQuote
    var lineLimit = 2
    @Environment(\.threadSurface) private var surface

    private static let thumbnailSize: CGFloat = 34

    var body: some View {
        HStack(spacing: 8) {
            if let path = quote.thumbnailPath {
                StorageImageView(path: path)
                    .frame(width: Self.thumbnailSize, height: Self.thumbnailSize)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1) {
                if let senderName = quote.senderName {
                    Text(senderName)
                        .fontWeight(.semibold)
                        .lineLimit(1)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let symbol = quote.symbol {
                        Image(systemName: symbol)
                    }
                    Text(verbatim: quote.text)
                        .italic(quote.senderName == nil)
                        .lineLimit(lineLimit)
                        .multilineTextAlignment(.leading)
                }
                .foregroundStyle(surface.captionStyle)
            }
        }
        .font(.caption)
        .foregroundStyle(.primary)
        .padding(.leading, 11)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(barColor)
                .frame(width: 3)
        }
        .accessibilityElement()
        .accessibilityLabel(quote.accessibilityLabel)
    }

    private var barColor: Color {
        guard let hex = quote.senderColorHex else { return .secondary }
        return surface.isOverPhoto ? AvatarPalette.color(from: hex) : ProfileAccent.edgeOnThread(hex)
    }
}

/// The quote on a reply. Tap to jump to the original; long-press acts on the reply itself.
struct ReplyQuoteView: View {
    let quote: ReplyQuote
    var onTap: () -> Void = {}
    var onLongPress: () -> Void = {}
    @Environment(\.threadSurface) private var surface

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ReplyQuoteContent(quote: quote)
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .background {
                if surface == .photo {
                    ThreadPanelBackground(cornerRadius: 10)
                } else {
                    // Darkens or lightens whatever it is on: the thread, a card, or paper.
                    shape.fill(Color.primary.opacity(0.07))
                }
            }
            .contentShape(shape)
            .onTapGesture {
                if quote.originalId != nil { onTap() }
            }
            .onLongPressGesture(perform: onLongPress)
            .accessibilityAddTraits(quote.originalId == nil ? [] : .isButton)
            .accessibilityHint(quote.originalId == nil ? "" : "Goes to the original message")
    }
}

/// Above the message box while writing a reply.
struct ReplyComposerBar: View {
    let quote: ReplyQuote
    let onCancel: () -> Void
    @Environment(\.threadSurface) private var surface

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrowshape.turn.up.left")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            ReplyQuoteContent(quote: quote, lineLimit: 1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel reply")
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .background {
            if surface == .photo {
                ThreadPanelBackground(cornerRadius: 10).padding(.horizontal, 8)
            }
        }
        .padding(.top, 6)
    }
}

/// Briefly tints the message a tapped quote jumped to.
struct ReplyJumpHighlight: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content.overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(isOn ? 0.22 : 0))
                .padding(-4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(.easeInOut(duration: 0.3), value: isOn)
        }
    }
}
