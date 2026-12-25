import SwiftUI

/// The photos and videos that go out with the next Send, above the message box.
struct StagedMediaStrip: View {
    let items: [StagedMedia]
    let onRemove: (UUID) -> Void
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // iPhone landscape has little room above the keyboard.
        let side: CGFloat = verticalSizeClass == .compact ? 52 : 80
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    StagedMediaThumbnail(
                        item: item, name: "\(item.kind.previewText) \(index + 1) of \(items.count)", side: side
                    ) { onRemove(item.id) }
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: side)
        .padding(.top, 8)
    }
}

private struct StagedMediaThumbnail: View {
    let item: StagedMedia
    /// Read by VoiceOver.
    let name: String
    let side: CGFloat
    let onRemove: () -> Void

    var body: some View {
        ZStack {
            Color.appSurface
            if let thumbnail = item.thumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
            } else if item.isLoading {
                ProgressView()
            } else if item.kind == .image {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
            }
            if item.kind == .video, !item.isLoading {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 28))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.5))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityAddTraits(.isImage)
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding(4)
                    // Easier to hit than the cross looks.
                    .frame(width: 44, height: 44, alignment: .topTrailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(name)")
        }
    }
}
