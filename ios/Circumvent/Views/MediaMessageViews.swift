import SwiftUI
import UIKit
import FirebaseFirestore

/// What the full-screen media viewer should show.
enum MediaViewerTarget: Identifiable, Equatable {
    case image(path: String, previewPath: String?)
    case video(path: String, previewPath: String? = nil)

    var id: String {
        switch self {
        case .image(let path, _): return "image:\(path)"
        case .video(let path, _): return "video:\(path)"
        }
    }

    var kind: MediaKind {
        switch self {
        case .image: return .image
        case .video: return .video
        }
    }

    var fileExtension: String {
        if case .image(let path, _) = self, MediaPaths.isGif(path) { return "gif" }
        return kind.fileExtension
    }

    init?(message: Message) {
        guard !message.isDeleted, let path = message.mediaPath, !path.isEmpty else { return nil }
        switch message.type {
        case .image: self = .image(path: path, previewPath: message.thumbnailPath)
        case .video: self = .video(path: path, previewPath: message.thumbnailPath)
        case .text, .audio, .memberAdded, .listChange: return nil
        }
    }
}

/// Loads a JPEG from Storage (with in-memory caching) and shows it filled to its frame.
struct StorageImageView: View {
    let path: String?
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Color.appSurface
                if failed || path == nil {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
        }
        .task(id: path) {
            guard let path else { return }
            if let cached = MediaImageCache.shared.cachedImage(for: path) {
                image = cached
                return
            }
            failed = false
            image = await MediaImageCache.shared.image(for: path)
            failed = image == nil
        }
    }
}

/// Plays a GIF from Storage over its still thumbnail, which stays if the GIF doesn't load.
struct StorageGifView: View {
    let path: String
    let previewPath: String?

    @State private var data: Data?

    var body: some View {
        ZStack {
            if let data {
                AnimatedGifView(data: data)
            } else {
                StorageImageView(path: previewPath)
            }
        }
        .task(id: path) {
            data = MediaImageCache.shared.cachedGif(for: path)
            if data == nil { data = await MediaImageCache.shared.gif(for: path) }
        }
    }
}

/// Photo / video content inside a message bubble.
struct MediaBubbleContent: View {
    let message: Message
    var onOpen: () -> Void = {}
    var onLongPress: () -> Void = {}

    var body: some View {
        let size = ImageSizing.bubbleSize(width: message.width, height: message.height)
        picture
            .frame(width: size.width, height: size.height)
            .overlay {
                if message.type == .video {
                    VideoBadgeOverlay(durationSeconds: message.durationSeconds)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture(perform: onOpen)
            .onLongPressGesture(perform: onLongPress)
            .accessibilityElement()
            .accessibilityLabel(message.type == .video ? "Video" : message.gifMediaPath != nil ? "GIF" : "Photo")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens full screen. Long-press to react.")
    }

    @ViewBuilder
    private var picture: some View {
        if let gifPath = message.gifMediaPath {
            StorageGifView(path: gifPath, previewPath: message.previewImagePath)
        } else {
            StorageImageView(path: message.previewImagePath)
        }
    }
}

struct VideoBadgeOverlay: View {
    let durationSeconds: Double?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "play.circle.fill")
                .font(.system(size: 48))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.45))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if let durationSeconds {
                Text(MediaDuration.label(seconds: durationSeconds))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(8)
            }
        }
    }
}

/// Outgoing bubble for a photo/video/voice message that is still uploading or failed to send.
struct PendingMediaBubble: View {
    let item: PendingMedia
    let onRetry: () -> Void
    let onDiscard: () -> Void
    /// nil: right-aligned like an outgoing bubble (Bubbles style).
    /// Otherwise left-aligned, indented by this much (every other style).
    var leadingInset: CGFloat? = nil
    @Environment(\.threadSurface) private var surface
    @Environment(AppSession.self) private var appSession: AppSession?

    var body: some View {
        HStack {
            if leadingInset == nil { Spacer(minLength: 48) }
            VStack(alignment: leadingInset == nil ? .trailing : .leading, spacing: 4) {
                if let text = item.text {
                    pendingText(text)
                } else if item.kind == .audio {
                    if surface.isOverPhoto {
                        PendingVoiceContent(
                            item: item,
                            background: Color(.systemBackground),
                            fill: ThreadGlass.panel(),
                            foreground: .primary
                        )
                    } else if leadingInset == nil {
                        PendingVoiceContent(item: item)
                    } else {
                        PendingVoiceContent(item: item, background: Color.appSurface, foreground: .primary)
                    }
                } else {
                    let size = ImageSizing.bubbleSize(width: item.width, height: item.height)
                    ZStack {
                        preview
                            .frame(width: size.width, height: size.height)
                            .opacity(item.isFailed ? 0.5 : 0.75)
                        overlay
                    }
                    .frame(width: size.width, height: size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }

                if item.isFailed {
                    VStack(alignment: leadingInset == nil ? .trailing : .leading, spacing: 4) {
                        Text(item.failureMessage ?? "Not delivered")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(leadingInset == nil ? .trailing : .leading)
                            .frame(maxWidth: 240, alignment: leadingInset == nil ? .trailing : .leading)
                        HStack(spacing: 12) {
                            Button("Discard", role: .destructive, action: onDiscard)
                            if item.canRetry {
                                Button("Retry", action: onRetry)
                                    .fontWeight(.semibold)
                            }
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                    }
                    .padding(surface.isOverPhoto ? 8 : 0)
                    .background {
                        // Nearly solid: red text needs it over a photo.
                        if surface.isOverPhoto {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.systemBackground).opacity(0.92))
                        }
                    }
                } else {
                    Text(statusText)
                        .font(.caption2)
                        .foregroundStyle(surface.captionStyle)
                        .modifier(PhotoChip())
                }
            }
            .padding(.leading, leadingInset ?? 0)
            if leadingInset != nil { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .contain)
    }

    /// Laid out like the message it becomes.
    private func pendingText(_ text: PendingText) -> some View {
        let message = text.text.trimmed()
        let hasBubble = text.effect != nil || BigEmoji.count(in: message) == nil
        let colors = textColors
        return FormattedMessageText(
            richText: message,
            background: colors.solid,
            textColor: colors.text,
            mentionedNames: Array(text.mentions.values)
        )
        .foregroundStyle(colors.text)
        .padding(.horizontal, hasBubble ? 12 : 4)
        .padding(.vertical, hasBubble ? 8 : 0)
        .background(hasBubble ? colors.fill : .clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        // Paler text would be hard to read over a background photo.
        .opacity(surface.isOverPhoto ? 1 : 0.8)
    }

    private var textColors: (fill: Color, solid: Color, text: Color) {
        let hex = leadingInset == nil ? appSession?.profile?.avatarColor : nil
        let textHex = appSession?.profile?.bubbleTextColor
        if surface.isOverPhoto {
            guard let glass = ThreadGlass.bubble(hex: hex, textHex: textHex) else {
                return (ThreadGlass.panel(), Color(.systemBackground), .primary)
            }
            return (glass.fill, glass.solid, glass.text)
        }
        if let colors = ProfileBubbleColors(hex: hex, textHex: textHex) {
            return (colors.background, colors.background, colors.foreground)
        }
        return leadingInset == nil
            ? (.accentFill, .accentFill, .onAccentFill)
            : (.appSurface, .appSurface, .primary)
    }

    @ViewBuilder
    private var preview: some View {
        if let data = item.previewJPEG, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color.appSurface
        }
    }

    @ViewBuilder
    private var overlay: some View {
        switch item.phase {
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 36))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
                .accessibilityLabel("Not delivered")
        case .waiting, .preparing:
            ProgressView()
                .controlSize(.large)
                .tint(.white)
        case .uploading(let value):
            ProgressView(value: value)
                .progressViewStyle(.circular)
                .tint(.white)
                .scaleEffect(1.4)
                .accessibilityLabel("Uploading \(Int(value * 100)) percent")
        case .sending:
            ProgressView()
                .tint(.white)
        }
    }

    private var statusText: String {
        let noun = item.kind.noun
        switch item.phase {
        case .waiting: return "Sends after the \(noun)"
        case .preparing: return "Preparing \(noun)…"
        case .uploading(let value): return "Uploading \(Int((value * 100).rounded()))%"
        case .sending: return "Sending…"
        case .failed: return "Not delivered"
        }
    }
}

/// Full-screen viewer for a photo or video. Swiping sideways goes to the others in `items`.
struct MediaViewer: View {
    /// Oldest first. More may be added while this is open.
    let items: [MediaViewerItem]
    @Environment(\.dismiss) private var dismiss
    @State private var currentId: String
    /// How far a swipe down has pulled the photo or video away from its resting place.
    @State private var swipeOffset: CGSize = .zero
    @State private var isLeaving = false
    @State private var containerHeight: CGFloat = 0
    @State private var exporter = MediaExporter()

    init(items: [MediaViewerItem], startId: String) {
        self.items = items
        _currentId = State(initialValue: startId)
    }

    var body: some View {
        let chromeOpacity = PhotoSwipeDismiss.backgroundOpacity(for: swipeOffset)
        ZStack(alignment: .top) {
            Color.black
                .opacity(chromeOpacity)
                .ignoresSafeArea()
            MediaViewerPager(items: items, currentId: $currentId, onSwipe: handleSwipe)
                .ignoresSafeArea()
                .offset(swipeOffset)
                .allowsHitTesting(!isLeaving)
            if let index = items.firstIndex(where: { $0.id == currentId }) {
                topBar(index: index)
                    .opacity(chromeOpacity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { containerHeight = $0 }
        .statusBarHidden()
        .sheet(item: $exporter.sharedFile) { file in
            ShareSheet(file: file.url)
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        .mediaExportAlert($exporter.problem)
        .sensoryFeedback(.success, trigger: exporter.didSave) { _, saved in saved }
        .task(id: exporter.didSave) {
            guard exporter.didSave else { return }
            AccessibilityNotification.Announcement("Saved to Photos").post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { exporter.clearSavedMark() }
        }
        .onChange(of: currentId) { exporter.cancelShare() }
        .onChange(of: items) { _, items in
            // The photo or video on screen was deleted.
            if !items.contains(where: { $0.id == currentId }) { dismiss() }
        }
        .onDisappear { exporter.close() }
        // Lets the chat show through as the black background fades during a swipe.
        .presentationBackground(.clear)
    }

    private static let buttonsWidth: CGFloat = 140

    private func topBar(index: Int) -> some View {
        HStack(spacing: 0) {
            Group {
                if items.count > 1 {
                    let label = PositionLabel(text: MediaViewerPages.positionLabel(index: index, count: items.count))
                    // In the middle of the screen, or of what the buttons leave where that is too narrow.
                    ViewThatFits(in: .horizontal) {
                        label.padding(.leading, Self.buttonsWidth)
                        label
                    }
                }
            }
            .frame(maxWidth: .infinity)
            buttons(for: items[index].target)
                .frame(width: Self.buttonsWidth)
        }
        .padding(8)
    }

    private func buttons(for target: MediaViewerTarget) -> some View {
        // Another photo's save or share can still be running after a swipe.
        let isShown = exporter.target == target
        let didSave = isShown && exporter.didSave
        return HStack(spacing: 4) {
            ViewerButton(
                title: didSave ? "Saved" : "Save",
                systemImage: didSave ? "checkmark" : "square.and.arrow.down",
                isBusy: isShown && exporter.activity == .saving
            ) {
                Task { await exporter.save(target) }
            }
            .disabled(exporter.activity != nil)
            ViewerButton(
                title: "Share",
                systemImage: "square.and.arrow.up",
                isBusy: isShown && exporter.activity == .preparingShare
            ) {
                Task { await exporter.share(target) }
            }
            .disabled(exporter.activity != nil)
            ViewerButton(title: "Close", systemImage: "xmark") { dismiss() }
        }
    }

    private func handleSwipe(_ swipe: ViewerSwipe) {
        guard !isLeaving else { return }
        switch swipe {
        case .moved(let translation):
            swipeOffset = CGSize(width: translation.width, height: max(translation.height, 0))
        case .ended(let translation, let velocity):
            if PhotoSwipeDismiss.shouldDismiss(translation: translation, velocity: velocity) {
                leave()
            } else {
                springBack()
            }
        case .cancelled:
            springBack()
        }
    }

    private func springBack() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { swipeOffset = .zero }
    }

    /// Carries the photo or video off the bottom of the screen, then closes the viewer.
    private func leave() {
        isLeaving = true
        withAnimation(.easeOut(duration: 0.2)) {
            swipeOffset.height = max(containerHeight * 1.2, PhotoSwipeDismiss.fadeDistance)
        } completion: {
            closeWithoutAnimation()
        }
    }

    /// The photo or video has already left the screen, so skip the cover's own slide-down.
    private func closeWithoutAnimation() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dismiss() }
    }
}

/// The viewer opened from a chat: swipes through every photo and video in it.
struct ChatMediaViewer: View {
    let chatId: String
    /// The messages loaded in the chat, which may not go back to its first photo.
    let messages: [Message]
    let startId: String

    @State private var album: [Message] = []
    @State private var listener: ListenerRegistration?

    var body: some View {
        MediaViewer(items: MediaViewerPages.items(thread: messages, album: album), startId: startId)
            .onAppear {
                guard listener == nil else { return }
                listener = ChatRepository().listenToMedia(chatId: chatId) { result in
                    // Without it, the loaded messages can still be swiped through.
                    if case .success(let snapshot) = result, snapshot.messages != album { album = snapshot.messages }
                }
            }
            .onDisappear {
                listener?.remove()
                listener = nil
            }
    }
}

/// Which photo or video this is, such as "3 of 12".
private struct PositionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.medium).monospacedDigit())
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(white: 0.25).opacity(0.6), in: Capsule())
            .frame(height: 44)
            .allowsHitTesting(false)
    }
}

/// Round button over a full-screen photo or video; dark enough to read on a bright photo.
private struct ViewerButton: View {
    let title: String
    let systemImage: String
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color(white: 0.25).opacity(0.8))
                if isBusy {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 34, height: 34)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isBusy ? "In progress" : "")
    }
}

/// The iPhone share sheet.
private struct ShareSheet: UIViewControllerRepresentable {
    let file: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [file], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Decides when a drag on a full-screen photo or video closes the viewer.
enum PhotoSwipeDismiss {
    static let dismissDistance: CGFloat = 120
    static let flickDistance: CGFloat = 20
    static let flickVelocity: CGFloat = 800
    /// Upward speed at release that means the person changed their mind.
    static let cancelVelocity: CGFloat = -200
    static let fadeDistance: CGFloat = 350

    /// Only a mostly-downward drag on a photo that isn't zoomed in starts a dismissal.
    static func shouldBegin(translation: CGSize, scale: CGFloat) -> Bool {
        scale <= 1 && translation.height > abs(translation.width)
    }

    /// Far enough, or fast enough, and not heading back up.
    static func shouldDismiss(translation: CGSize, velocity: CGSize) -> Bool {
        guard velocity.height > cancelVelocity else { return false }
        if translation.height >= dismissDistance { return true }
        return translation.height >= flickDistance && velocity.height >= flickVelocity
    }

    /// The player keeps its timeline along the bottom edge; drags that start there are for scrubbing.
    static let timelineHeight: CGFloat = 90

    static func isOnTimeline(y: CGFloat, playerHeight: CGFloat, bottomInset: CGFloat) -> Bool {
        y > playerHeight - bottomInset - timelineHeight
    }

    static func backgroundOpacity(for offset: CGSize) -> Double {
        1 - Double(min(max(offset.height / fadeDistance, 0), 1))
    }
}
