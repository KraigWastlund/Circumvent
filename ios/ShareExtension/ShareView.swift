import SwiftUI

struct ShareView: View {
    @Bindable var model: ShareModel
    @State private var search = ""

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .appScreenBackground(grouped: true)
                .navigationTitle("Yak Yak")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if case .finished = model.phase {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { model.done() }
                        }
                    } else {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { model.cancel() }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Send") { model.send() }
                                .disabled(!model.canSend)
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView("Loading…")
        case .signedOut:
            ContentUnavailableView(
                "Open Yak Yak First",
                systemImage: "person.crop.circle",
                description: Text("Open the Yak Yak app and make sure you're signed in. Then share this again.")
            )
        case .loadFailed:
            ContentUnavailableView {
                Label("Can't Load Your Chats", systemImage: "wifi.slash")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try Again") { model.start() }
                    .buttonStyle(.bordered)
            }
        case .finished(let problem):
            ContentUnavailableView(
                model.hasSentMedia ? "Not Everything Was Sent" : "Couldn't Send",
                systemImage: "exclamationmark.triangle",
                description: Text(problem)
            )
        case .choosing, .sending, .sendFailed:
            picker
        }
    }

    private var picker: some View {
        List {
            Section {
                if !model.media.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.media) { SharedMediaThumbnail(item: $0) }
                        }
                    }
                }
                TextField(model.media.isEmpty ? "Yak" : "Add a message", text: $model.text, axis: .vertical)
                    .lineLimit(1...5)
                if let problem = model.textProblem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                if model.unsupportedCount > 0 {
                    Text(model.unsupportedCount == 1
                        ? "1 item can't be sent. You can share photos, videos, links and text."
                        : "\(model.unsupportedCount) items can't be sent. You can share photos, videos, links and text.")
                }
            }
            .disabled(model.isSending)

            Section("Send To") {
                let chats = model.chats.filter { ShareLogic.matches(title: model.title(of: $0), search: search) }
                ForEach(chats) { chat in
                    Button {
                        model.selectedChatId = chat.id
                    } label: {
                        row(chat)
                    }
                    .accessibilityAddTraits(chat.id == model.selectedChatId ? .isSelected : [])
                }
                if chats.isEmpty {
                    Text(model.chats.isEmpty ? "You have no chats yet. Start one in Yak Yak." : "No chats found.")
                        .foregroundStyle(Color.smallPrint)
                }
            }
            .disabled(!model.canChangeChat)
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search chats")
        .safeAreaInset(edge: .bottom) { status }
    }

    private func row(_ chat: Chat) -> some View {
        HStack(spacing: 12) {
            avatar(chat)
                .accessibilityHidden(true)
            Text(model.title(of: chat))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if chat.id == model.selectedChatId {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func avatar(_ chat: Chat) -> some View {
        if chat.isGroup {
            GroupAvatarView(
                cluster: ChatListRowLogic.cluster(for: chat, currentUid: model.currentUid),
                profiles: model.profiles,
                size: 40
            )
        } else {
            let other = ChatIdentity.otherMemberId(in: chat, currentUid: model.currentUid).flatMap { model.profiles[$0] }
            AvatarView(
                name: other?.displayName ?? model.title(of: chat),
                colorHex: other?.avatarColor ?? AvatarPalette.colors[0],
                photoURL: other?.photoURL
            )
        }
    }

    @ViewBuilder
    private var status: some View {
        switch model.phase {
        case .sending(let label, let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text(label).font(.subheadline)
                if let progress {
                    ProgressView(value: progress)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
            .statusBar()
        case .sendFailed(let message):
            HStack(spacing: 12) {
                Text(message).font(.subheadline)
                Spacer(minLength: 0)
                Button("Try Again") { model.send() }
                    .disabled(!model.canSend)
            }
            .statusBar()
        default:
            EmptyView()
        }
    }
}

private extension View {
    func statusBar() -> some View {
        padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
    }
}

private struct SharedMediaThumbnail: View {
    let item: SharedMedia
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(.secondarySystemFill)
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: item.kind == .video ? "video" : "photo")
                    .foregroundStyle(Color.smallPrint)
            }
            if image != nil, item.kind == .video {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white, .black.opacity(0.5))
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.kind == .video ? "Video" : "Photo")
        .task { image = await item.thumbnail(maxPixel: 216) }
    }
}
