import SwiftUI
import FirebaseFirestore

/// Every photo and video in a chat, newest first. Tapping one opens it full screen.
struct ChatAlbumView: View {
    let chatId: String

    @Environment(AppSession.self) private var appSession
    @State private var album: ChatAlbum = .loading
    /// What the full-screen viewer swipes through; kept while the album reloads.
    @State private var loadedItems: [Message] = []
    @State private var listener: ListenerRegistration?
    @State private var viewerTarget: MediaViewerItem?

    private let repository = ChatRepository()
    private static let spacing: CGFloat = 2

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .appScreenBackground()
            .navigationTitle("Photos & Videos")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: startListening)
            .onDisappear(perform: stopListening)
            .onChange(of: album) { _, album in
                if case .loaded(let items) = album { loadedItems = items }
            }
            .fullScreenCover(item: $viewerTarget) { opened in
                MediaViewer(items: MediaViewerPages.items(thread: loadedItems), startId: opened.id)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch album {
        case .loading:
            ProgressView()
        case .loaded(let items) where items.isEmpty:
            ContentUnavailableView(
                "No Photos or Videos",
                systemImage: "photo.on.rectangle.angled",
                description: Text("Photos and videos sent in this chat show up here.")
            )
        case .loaded(let items):
            grid(items)
        case .waitingForServer:
            // Normally over in a moment; stays up while offline.
            ProgressView("Waiting for connection…")
        case .failed:
            ContentUnavailableView {
                Label("Couldn't Load Photos", systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Try Again") {
                    stopListening()
                    album = .loading
                    startListening()
                }
            }
        }
    }

    private func grid(_ items: [Message]) -> some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 110), spacing: Self.spacing)],
                spacing: Self.spacing
            ) {
                ForEach(items) { message in
                    Button {
                        VoicePlayer.shared.pause()
                        viewerTarget = MediaViewerItem(message: message)
                    } label: {
                        AlbumCell(message: message)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(accessibilityLabel(for: message))
                    .accessibilityHint("Opens full screen.")
                }
            }
        }
    }

    private func accessibilityLabel(for message: Message) -> String {
        let kind = message.type == .video ? "Video" : "Photo"
        let sender = message.senderId == appSession.auth.userId
            ? "you"
            : appSession.name(for: message.senderId, inChatId: chatId) ?? "a family member"
        return "\(kind) from \(sender), \(message.createdAt.formatted(date: .long, time: .shortened))"
    }

    private func startListening() {
        guard listener == nil else { return }
        listener = repository.listenToMedia(chatId: chatId) { result in
            switch result {
            case .success(let snapshot):
                album = ChatAlbum(messages: snapshot.messages, isFromCache: snapshot.isFromCache)
            case .failure:
                album = .failed
            }
        }
    }

    private func stopListening() {
        listener?.remove()
        listener = nil
    }
}

/// One square in the album.
private struct AlbumCell: View {
    let message: Message

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay { StorageImageView(path: message.previewImagePath) }
            .overlay {
                if message.type == .video {
                    VideoBadgeOverlay(durationSeconds: message.durationSeconds)
                }
            }
            .clipped()
            // A filled image is larger than its square; keep taps inside it.
            .contentShape(Rectangle())
    }
}
