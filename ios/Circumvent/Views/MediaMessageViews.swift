import SwiftUI
import AVKit
import UIKit

/// What the full-screen media viewer should show.
enum MediaViewerTarget: Identifiable, Equatable {
    case image(path: String, previewPath: String?)
    case video(path: String)

    var id: String {
        switch self {
        case .image(let path, _): return "image:\(path)"
        case .video(let path): return "video:\(path)"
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
        case .video: self = .video(path: path)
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

/// Full-screen viewer: zoomable photo or AVKit video player.
struct MediaViewer: View {
    let target: MediaViewerTarget
    @Environment(\.dismiss) private var dismiss
    /// How far a swipe down has pulled the photo or video away from its resting place.
    @State private var swipeOffset: CGSize = .zero
    @State private var exporter = MediaExporter()
    @Environment(\.openURL) private var openURL

    var body: some View {
        let chromeOpacity = PhotoSwipeDismiss.backgroundOpacity(for: swipeOffset)
        ZStack(alignment: .topTrailing) {
            Color.black
                .opacity(chromeOpacity)
                .ignoresSafeArea()
            switch target {
            case .image(let path, let previewPath):
                ZoomableStorageImage(
                    path: path,
                    previewPath: previewPath,
                    swipeOffset: $swipeOffset,
                    onSwipeAway: closeWithoutAnimation
                )
            case .video(let path):
                StorageVideoPlayer(
                    path: path,
                    swipeOffset: $swipeOffset,
                    onSwipeAway: closeWithoutAnimation
                )
            }
            controls
                .opacity(chromeOpacity)
        }
        .statusBarHidden()
        .sheet(item: $exporter.sharedFile) { file in
            ShareSheet(file: file.url)
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        .alert(
            exporter.problem?.title ?? "",
            isPresented: Binding(
                get: { exporter.problem != nil },
                set: { if !$0 { exporter.problem = nil } }
            ),
            presenting: exporter.problem
        ) { problem in
            if problem == .savingNotAllowed {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { problem in
            Text(problem.message)
        }
        .sensoryFeedback(.success, trigger: exporter.didSave) { _, saved in saved }
        .task(id: exporter.didSave) {
            guard exporter.didSave else { return }
            AccessibilityNotification.Announcement("Saved to Photos").post()
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { exporter.clearSavedMark() }
        }
        .onDisappear { exporter.close() }
        // Lets the chat show through as the black background fades during a swipe.
        .presentationBackground(.clear)
    }

    private var controls: some View {
        HStack(spacing: 4) {
            ViewerButton(
                title: exporter.didSave ? "Saved" : "Save",
                systemImage: exporter.didSave ? "checkmark" : "square.and.arrow.down",
                isBusy: exporter.activity == .saving
            ) {
                Task { await exporter.save(target) }
            }
            .disabled(exporter.activity != nil)
            ViewerButton(
                title: "Share",
                systemImage: "square.and.arrow.up",
                isBusy: exporter.activity == .preparingShare
            ) {
                Task { await exporter.share(target) }
            }
            .disabled(exporter.activity != nil)
            ViewerButton(title: "Close", systemImage: "xmark") { dismiss() }
        }
        .padding(8)
    }

    /// The photo or video has already left the screen, so skip the cover's own slide-down.
    private func closeWithoutAnimation() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dismiss() }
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

struct ZoomableStorageImage: View {
    let path: String
    let previewPath: String?
    @Binding var swipeOffset: CGSize
    /// Called once a swipe down has carried the photo off screen.
    let onSwipeAway: () -> Void

    /// What the current drag does. Chosen when it starts so it can't change meaning midway.
    private enum DragMode {
        case pan, swipeAway, ignored
    }

    @State private var image: UIImage?
    /// Set when the photo is an animated GIF; plays over `image`, its first frame.
    @State private var gif: Data?
    @State private var failed = false
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var dragMode: DragMode?
    @State private var isLeaving = false
    @State private var containerHeight: CGFloat = 0
    // These reset even when the system cancels a gesture, which skips onEnded.
    @GestureState private var isDragging = false
    @GestureState private var isMagnifying = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        if let gif { AnimatedGifView(data: gif) }
                    }
                    .scaleEffect(scale)
                    .offset(offset)
                    .accessibilityLabel("Photo")
            } else if failed {
                Label("Couldn't load photo", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .offset(swipeOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The whole screen takes gestures, including the black bars around the photo.
        .contentShape(Rectangle())
        .gesture(magnify.simultaneously(with: drag))
        .onTapGesture(count: 2, perform: toggleZoom)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { containerHeight = $0 }
        .onChange(of: isDragging) { _, dragging in
            guard !dragging else { return }
            // Next turn, so a normal release is always judged by onEnded first.
            DispatchQueue.main.async {
                if !isDragging { finishDrag() }
            }
        }
        .task(id: path) {
            if let previewPath, let preview = MediaImageCache.shared.cachedImage(for: previewPath) {
                image = preview
            }
            if MediaPaths.isGif(path) {
                if let data = await MediaImageCache.shared.gif(for: path), let first = UIImage(data: data) {
                    image = first
                    gif = data
                } else if image == nil {
                    failed = true
                }
            } else if let full = await MediaImageCache.shared.image(for: path) {
                image = full
            } else if image == nil {
                failed = true
            }
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .updating($isMagnifying) { _, state, _ in state = true }
            .onChanged { value in
                guard image != nil, !isLeaving else { return }
                if let dragMode, dragMode != .pan {
                    // A second finger landed: this is a zoom, not a swipe.
                    self.dragMode = .pan
                    springBack()
                }
                scale = min(max(lastScale * value.magnification, 1), 5)
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1 { resetPosition() }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .updating($isDragging) { _, state, _ in state = true }
            .onChanged { value in
                guard !isLeaving else { return }
                let mode = dragMode ?? startingMode(for: value.translation)
                dragMode = mode
                switch mode {
                case .pan:
                    guard scale > 1 else { return }
                    offset = CGSize(
                        width: lastOffset.width + value.translation.width,
                        height: lastOffset.height + value.translation.height
                    )
                case .swipeAway:
                    swipeOffset = CGSize(width: value.translation.width, height: max(value.translation.height, 0))
                case .ignored:
                    break
                }
            }
            .onEnded { value in
                if dragMode == .swipeAway,
                   PhotoSwipeDismiss.shouldDismiss(translation: value.translation, velocity: value.velocity) {
                    leave()
                }
                finishDrag()
            }
    }

    private func startingMode(for translation: CGSize) -> DragMode {
        if scale > 1 || isMagnifying { return .pan }
        return PhotoSwipeDismiss.shouldBegin(translation: translation, scale: scale) ? .swipeAway : .ignored
    }

    /// Runs when a drag ends or is cancelled; safe to call twice.
    private func finishDrag() {
        dragMode = nil
        lastOffset = offset
        if !isLeaving { springBack() }
    }

    private func springBack() {
        guard swipeOffset != .zero else { return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { swipeOffset = .zero }
    }

    /// Carries the photo off the bottom of the screen, then closes the viewer.
    private func leave() {
        isLeaving = true
        withAnimation(.easeOut(duration: 0.2)) {
            swipeOffset.height = max(containerHeight * 1.2, PhotoSwipeDismiss.fadeDistance)
        } completion: {
            onSwipeAway()
        }
    }

    private func toggleZoom() {
        guard image != nil, !isLeaving else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            if scale > 1 {
                scale = 1
                lastScale = 1
                resetPosition()
            } else {
                scale = 2.5
                lastScale = 2.5
            }
        }
    }

    private func resetPosition() {
        offset = .zero
        lastOffset = .zero
    }
}

struct StorageVideoPlayer: View {
    let path: String
    @Binding var swipeOffset: CGSize
    /// Called once a swipe down has carried the video off screen.
    let onSwipeAway: () -> Void

    @State private var player: AVPlayer?
    @State private var failed = false
    @State private var isLeaving = false
    @State private var containerHeight: CGFloat = 0
    private let repository = MediaRepository()

    var body: some View {
        ZStack {
            // Present while loading too, so a swipe closes the viewer at any point.
            SwipeablePlayer(player: player, onSwipe: handleSwipe)
                .ignoresSafeArea()
            if player == nil {
                Group {
                    if failed {
                        Label("Couldn't load video", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .offset(swipeOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { containerHeight = $0 }
        .task(id: path) {
            do {
                let url = try await repository.downloadURL(path: path)
                // Closed while loading: don't start sound with nothing on screen.
                guard !Task.isCancelled, !isLeaving else { return }
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let player = AVPlayer(url: url)
                self.player = player
                player.play()
            } catch {
                failed = true
            }
        }
        .onDisappear {
            player?.pause()
        }
    }

    private func handleSwipe(_ swipe: SwipeablePlayer.Swipe) {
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

    /// Carries the video off the bottom of the screen, then closes the viewer.
    private func leave() {
        isLeaving = true
        player?.pause()
        withAnimation(.easeOut(duration: 0.2)) {
            swipeOffset.height = max(containerHeight * 1.2, PhotoSwipeDismiss.fadeDistance)
        } completion: {
            onSwipeAway()
        }
    }
}

/// The system video player with a swipe down that leaves its own controls alone.
/// SwiftUI's `VideoPlayer` offers no way to tell a swipe from a drag on the timeline.
private struct SwipeablePlayer: UIViewControllerRepresentable {
    enum Swipe {
        case moved(CGSize)
        case ended(translation: CGSize, velocity: CGSize)
        case cancelled
    }

    let player: AVPlayer?
    let onSwipe: (Swipe) -> Void

    func makeUIViewController(context: Context) -> SwipeablePlayerController {
        SwipeablePlayerController()
    }

    func updateUIViewController(_ controller: SwipeablePlayerController, context: Context) {
        controller.onSwipe = onSwipe
        controller.show(player)
    }
}

private final class SwipeablePlayerController: UIViewController, UIGestureRecognizerDelegate {
    var onSwipe: ((SwipeablePlayer.Swipe) -> Void)?
    private let playerController = AVPlayerViewController()

    func show(_ player: AVPlayer?) {
        guard playerController.player !== player else { return }
        playerController.player = player
        playerController.showsPlaybackControls = player != nil
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        playerController.showsPlaybackControls = playerController.player != nil
        playerController.allowsPictureInPicturePlayback = false
        addChild(playerController)
        // Clear, so the viewer's own black background is what fades during a swipe.
        playerController.view.backgroundColor = .clear
        playerController.view.frame = view.bounds
        playerController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerController.view)
        playerController.didMove(toParent: self)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        // Measured in the window because this view moves with the finger.
        let translation = pan.translation(in: view.window)
        let velocity = pan.velocity(in: view.window)
        let moved = CGSize(width: translation.x, height: translation.y)
        switch pan.state {
        case .began, .changed:
            onSwipe?(.moved(moved))
        case .ended:
            onSwipe?(.ended(translation: moved, velocity: CGSize(width: velocity.x, height: velocity.y)))
        case .cancelled, .failed:
            onSwipe?(.cancelled)
        default:
            break
        }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard playerController.player != nil else { return true }
        if PhotoSwipeDismiss.isOnTimeline(
            y: touch.location(in: view).y,
            playerHeight: view.bounds.height,
            bottomInset: view.safeAreaInsets.bottom
        ) { return false }
        // Volume and other player controls keep their own drags. A control that covers
        // most of the screen is only a tap catcher, so it doesn't count.
        var touched = touch.view
        while let current = touched, current !== view {
            if current is UIControl, current.bounds.height < view.bounds.height / 2 { return false }
            touched = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        var direction = pan.translation(in: view.window)
        if direction == .zero { direction = pan.velocity(in: view.window) }
        return PhotoSwipeDismiss.shouldBegin(
            translation: CGSize(width: direction.x, height: direction.y),
            scale: 1
        )
    }

    /// The player's own recognizers must not block the swipe, but a pinch and a swipe don't mix.
    func gestureRecognizer(
        _ recognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
        !(other is UIPinchGestureRecognizer)
    }
}
