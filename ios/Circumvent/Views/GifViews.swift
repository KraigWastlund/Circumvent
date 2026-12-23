import ImageIO
import SwiftUI
import UIKit

/// Downloads GIF files. Kept in memory only: KLIPY doesn't allow stored copies.
@MainActor
final class GifDataLoader {
    static let shared = GifDataLoader()

    private let cache = NSCache<NSString, NSData>()
    private let session = URLSession(configuration: .ephemeral)

    private init() {
        cache.totalCostLimit = 60 * 1024 * 1024
    }

    func cached(_ url: String) -> Data? {
        cache.object(forKey: url as NSString) as Data?
    }

    func data(for url: String) async throws -> Data {
        if let cached = cached(url) { return cached }
        guard GifMessage.isAllowedURL(url), let link = URL(string: url) else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: link)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { throw URLError(.cannotDecodeContentData) }
        cache.setObject(data as NSData, forKey: url as NSString, cost: data.count)
        return data
    }
}

/// Plays a GIF, looping, while it is on screen. ImageIO decodes it frame by frame, so long
/// GIFs don't fill memory.
private struct AnimatedGifView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> GifPlayerView { GifPlayerView() }

    func updateUIView(_ view: GifPlayerView, context: Context) { view.setData(data) }

    static func dismantleUIView(_ view: GifPlayerView, coordinator: ()) { view.stop() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: GifPlayerView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

private final class GifPlayerView: UIView {
    private var data: Data?
    /// Changes whenever playback stops or restarts, which ends the animation before it.
    private var playback = 0
    private var isPlaying = false

    init() {
        super.init(frame: .zero)
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setData(_ new: Data) {
        guard new != data else { return }
        stop()
        data = new
        playIfVisible()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { playIfVisible() }
    }

    func stop() {
        playback += 1
        isPlaying = false
    }

    private func playIfVisible() {
        guard window != nil, !isPlaying, let data else { return }
        playback += 1
        isPlaying = true
        let current = playback
        let options = [kCGImageAnimationLoopCount: kCFNumberPositiveInfinity] as CFDictionary
        let status = CGAnimateImageDataWithBlock(data as CFData, options) { [weak self] _, frame, stop in
            guard let self, self.playback == current else {
                stop.pointee = true
                return
            }
            self.layer.contents = frame
        }
        if status != noErr {
            // Not animated: show it as a still picture.
            layer.contents = UIImage(data: data)?.cgImage
        }
    }
}

/// Loads a GIF and plays it, filling its frame. Tap to try again if it didn't load.
struct RemoteGifView: View {
    let gif: GifAttachment

    @State private var data: Data?
    @State private var failed = false
    @State private var attempt = 0

    private struct LoadKey: Equatable {
        var url: String
        var attempt: Int
    }

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let data {
                AnimatedGifView(data: data)
            } else if failed {
                Button {
                    attempt += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("GIF didn't load. Try again")
            } else {
                ProgressView()
            }
        }
        .task(id: LoadKey(url: gif.url, attempt: attempt)) {
            failed = false
            data = GifDataLoader.shared.cached(gif.url)
            guard data == nil else { return }
            do {
                data = try await GifDataLoader.shared.data(for: gif.url)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}

/// GIF content inside a message bubble.
struct GifBubbleContent: View {
    let gif: GifAttachment
    var onLongPress: () -> Void = {}

    var body: some View {
        let size = ImageSizing.bubbleSize(width: gif.width, height: gif.height)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        RemoteGifView(gif: gif)
            .frame(width: size.width, height: size.height)
            .overlay(alignment: .bottomTrailing) {
                Text("KLIPY")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(8)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .contentShape(shape)
            .onLongPressGesture(perform: onLongPress)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(gif.title.map { "GIF: \($0)" } ?? "GIF")
            .accessibilityHint("Long-press to react.")
            .accessibilityAction(named: "React", onLongPress)
    }
}

/// Opens the GIF picker. Shows nothing until the app has a KLIPY key.
struct GifButton: View {
    let onPicked: (GifAttachment) -> Void

    @State private var showPicker = false

    var body: some View {
        if let client = KlipyClient.shared {
            Button {
                showPicker = true
            } label: {
                Text("GIF")
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(lineWidth: 1.8))
                    .frame(width: 34, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Send a GIF")
            .sheet(isPresented: $showPicker) {
                GifPickerView(client: client, onPicked: onPicked)
            }
        }
    }
}

/// Trending GIFs with a search field. Tapping one sends it and closes the picker.
struct GifPickerView: View {
    let client: KlipyClient
    let onPicked: (GifAttachment) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    /// The query `results` belong to; nil before the first load.
    @State private var loadedQuery: String?
    @State private var results: [GifResult] = []
    @State private var nextPage: Int?
    @State private var isLoadingMore = false
    @State private var errorText: String?
    @State private var attempt = 0

    private struct LoadKey: Equatable {
        var query: String
        var attempt: Int
    }

    private var query: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if results.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .scrollDismissesKeyboard(.immediately)
            // KLIPY requires this placeholder.
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search KLIPY"
            )
            .autocorrectionDisabled()
            .navigationTitle("GIFs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Text("Powered by KLIPY")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.smallPrint)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.bar)
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: LoadKey(query: query, attempt: attempt)) { await loadFirstPage() }
    }

    @ViewBuilder
    private var emptyState: some View {
        Group {
            if let errorText {
                VStack(spacing: 12) {
                    Text(errorText)
                        .foregroundStyle(Color.smallPrint)
                        .multilineTextAlignment(.center)
                    Button("Try Again") { attempt += 1 }
                }
            } else if loadedQuery == query {
                Text("No GIFs found.")
                    .foregroundStyle(Color.smallPrint)
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 60)
    }

    private var grid: some View {
        let columns = GifGrid.columns(results)
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 6) {
                column(columns.left)
                column(columns.right)
            }
            if let errorText {
                VStack(spacing: 6) {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(Color.smallPrint)
                        .multilineTextAlignment(.center)
                    Button("Try Again") { Task { await loadMore() } }
                }
            } else if isLoadingMore {
                ProgressView()
            }
        }
        .padding(8)
    }

    private func column(_ items: [GifResult]) -> some View {
        LazyVStack(spacing: 6) {
            ForEach(items) { item in
                Color.clear
                    .aspectRatio(CGFloat(item.preview.width) / CGFloat(item.preview.height), contentMode: .fit)
                    .overlay { RemoteGifView(gif: item.preview) }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture { pick(item) }
                    .accessibilityElement()
                    .accessibilityLabel(item.full.title ?? "GIF")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Sends this GIF")
                    .accessibilityAction { pick(item) }
                    .onAppear {
                        // Near the end of what's loaded.
                        if errorText == nil, results.suffix(6).contains(where: { $0.id == item.id }) {
                            Task { await loadMore() }
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func pick(_ item: GifResult) {
        let query = loadedQuery ?? ""
        onPicked(item.full)
        Task { await client.reportShare(slug: item.id, query: query) }
        dismiss()
    }

    private func loadFirstPage() async {
        let query = query
        guard query != loadedQuery || errorText != nil else { return }
        // Wait for a pause in typing, so each letter isn't its own search.
        if loadedQuery != nil, !query.isEmpty {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
        }
        errorText = nil
        do {
            let page = try await client.page(query: query, page: 1)
            guard !Task.isCancelled else { return }
            results = Self.unique(page.results)
            nextPage = page.hasNext ? 2 : nil
            loadedQuery = query
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            nextPage = nil
            loadedQuery = query
            errorText = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard let page = nextPage, !isLoadingMore, let query = loadedQuery, query == self.query else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        errorText = nil
        do {
            let more = try await client.page(query: query, page: page)
            // A new search may have replaced the results meanwhile.
            guard loadedQuery == query, nextPage == page else { return }
            results = Self.unique(results + more.results)
            nextPage = more.hasNext ? page + 1 : nil
        } catch {
            guard loadedQuery == query, nextPage == page else { return }
            errorText = error.localizedDescription
        }
    }

    /// Trending can shift between pages and repeat a GIF; ids must stay unique in the grid.
    private static func unique(_ results: [GifResult]) -> [GifResult] {
        var seen = Set<String>()
        return results.filter { seen.insert($0.id).inserted }
    }
}
