import SwiftUI

/// The chat list row with photos from this day in earlier years.
struct OnThisDayRow: View {
    let photos: [Message]
    var onOpen: (Message) -> Void

    @Environment(AppSession.self) private var appSession
    @ScaledMetric private var side: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("On This Day", systemImage: "calendar")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(photos) { photo in
                        Button { onOpen(photo) } label: { cell(photo) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(accessibilityLabel(for: photo))
                            .accessibilityHint("Opens full screen.")
                    }
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func cell(_ photo: Message) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            StorageImageView(path: photo.previewImagePath)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.bottom, 2)
            Text(yearsAgo(photo))
                .font(.caption.weight(.semibold))
            Text(chatTitle(photo))
                .font(.caption)
                .foregroundStyle(Color.smallPrint)
        }
        .lineLimit(1)
        .frame(width: side, alignment: .leading)
        // A filled image is larger than its square; keep taps inside the cell.
        .contentShape(Rectangle())
    }

    private func yearsAgo(_ photo: Message) -> String {
        OnThisDay.yearsAgo(photo.createdAt, now: Date(), calendar: OnThisDay.calendar)
    }

    private func chatTitle(_ photo: Message) -> String {
        appSession.chatList.first { $0.id == photo.chatId }.map(appSession.title(for:)) ?? ""
    }

    private func accessibilityLabel(for photo: Message) -> String {
        let sender = photo.senderId == appSession.auth.userId
            ? "you"
            : appSession.name(for: photo.senderId, inChatId: photo.chatId) ?? "a family member"
        return "Photo from \(sender) in \(chatTitle(photo)), \(yearsAgo(photo))"
    }
}
