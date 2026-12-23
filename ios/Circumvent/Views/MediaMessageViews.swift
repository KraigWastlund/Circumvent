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

    init?(message: Message) {
        guard !message.isDeleted, let path = message.mediaPath, !path.isEmpty else { return nil }
        switch message.type {
        case .image: self = .image(path: path, previewPath: message.thumbnailPath)
        case .video: self = .video(path: path)
        case .text, .audio, .memberAdded: return nil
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
                Color(.secondarySystemBackground)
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

/// Photo / video content inside a message bubble.
struct MediaBubbleContent: View {
    let message: Message
    var onOpen: () -> Void = {}
    var onLongPress: () -> Void = {}

    var body: some View {
        let size = ImageSizing.bubbleSize(width: message.width, height: message.height)
        StorageImageView(path: message.previewImagePath)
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
            .accessibilityLabel(message.type == .video ? "Video" : "Photo")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens full screen. Long-press to react.")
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

    var body: some View {
        HStack {
            if leadingInset == nil { Spacer(minLength: 48) }
            VStack(alignment: leadingInset == nil ? .trailing : .leading, spacing: 4) {
                if item.kind == .audio {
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
                        PendingVoiceContent(item: item, background: Color(.secondarySystemBackground), foreground: .primary)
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
                        .foregroundStyle(surface.captionStyle(.secondary))
                        .modifier(PhotoChip())
                }
            }
            .padding(.leading, leadingInset ?? 0)
            if leadingInset != nil { Spacer(minLength: 48) }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var preview: some View {
        if let data = item.previewJPEG, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Color(.secondarySystemBackground)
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
        case .preparing:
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

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            switch target {
            case .image(let path, let previewPath):
                ZoomableStorageImage(path: path, previewPath: previewPath)
            case .video(let path):
                StorageVideoPlayer(path: path)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .white.opacity(0.25))
                    .padding()
            }
            .accessibilityLabel("Close")
        }
        .statusBarHidden()
    }
}

struct ZoomableStorageImage: View {
    let path: String
    let previewPath: String?

    @State private var image: UIImage?
    @State private var failed = false
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnify.simultaneously(with: pan))
                    .onTapGesture(count: 2, perform: toggleZoom)
                    .accessibilityLabel("Photo")
            } else if failed {
                Label("Couldn't load photo", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: path) {
            if let previewPath, let preview = MediaImageCache.shared.cachedImage(for: previewPath) {
                image = preview
            }
            if let full = await MediaImageCache.shared.image(for: path) {
                image = full
            } else if image == nil {
                failed = true
            }
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(lastScale * value.magnification, 1), 5)
            }
            .onEnded { _ in
                lastScale = scale
                if scale <= 1 { resetPosition() }
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in lastOffset = offset }
    }

    private func toggleZoom() {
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
    @State private var player: AVPlayer?
    @State private var failed = false
    private let repository = MediaRepository()

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else if failed {
                Label("Couldn't load video", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: path) {
            do {
                let url = try await repository.downloadURL(path: path)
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
}
