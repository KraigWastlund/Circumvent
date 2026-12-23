import SwiftUI
import UIKit

/// Circular avatar: the profile photo when there is one and it loads, otherwise
/// the colored initials circle.
struct AvatarView: View {
    let name: String
    let colorHex: String
    var photoURL: String? = nil
    /// A locally picked photo that hasn't been uploaded yet (profile setup).
    var localImage: UIImage? = nil
    var size: CGFloat = 40

    @State private var loaded: UIImage?
    @State private var loadedURL: String?

    var body: some View {
        ZStack {
            Text(AvatarPalette.initials(from: name))
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(AvatarPalette.initialsColor(on: colorHex))
                .frame(width: size, height: size)
                .background(AvatarPalette.color(from: colorHex), in: Circle())
            if let image = displayedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .task(id: photoURL) {
            await load()
        }
    }

    private var displayedImage: UIImage? {
        if let localImage { return localImage }
        guard let photoURL, !photoURL.isEmpty else { return nil }
        if loadedURL == photoURL, let loaded { return loaded }
        return AvatarImageCache.shared.cachedImage(for: photoURL)
    }

    private func load() async {
        guard let photoURL, !photoURL.isEmpty else {
            loaded = nil
            loadedURL = nil
            return
        }
        let image = await AvatarImageCache.shared.image(for: photoURL)
        guard !Task.isCancelled else { return }
        loaded = image
        loadedURL = photoURL
    }
}

/// Overlapping circles for a group's members (photo, or initials in their profile color),
/// arranged inside a `size` square. One person fills the whole square.
struct GroupAvatarView: View {
    let cluster: ChatListRowLogic.Cluster
    let profiles: [String: PublicProfile]
    var size: CGFloat = 54

    var body: some View {
        ZStack {
            ForEach(Array(cluster.memberIds.enumerated()), id: \.element) { index, uid in
                let profile = profiles[uid]
                placed(at: index) {
                    AvatarView(
                        name: profile?.displayName ?? "",
                        colorHex: profile?.avatarColor ?? AvatarPalette.colors[0],
                        photoURL: profile?.photoURL,
                        size: diameter
                    )
                }
            }
            if cluster.overflow > 0 {
                placed(at: cluster.memberIds.count) {
                    Text("+\(cluster.overflow)")
                        .font(.system(size: diameter * 0.4, weight: .semibold))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .foregroundStyle(Color.smallPrint)
                        .frame(width: diameter, height: diameter)
                        .background(Color(.secondarySystemBackground), in: Circle())
                }
            }
        }
        .frame(width: size, height: size)
    }

    private var circleCount: Int {
        cluster.memberIds.count + (cluster.overflow > 0 ? 1 : 0)
    }

    private var diameter: CGFloat {
        switch circleCount {
        case 0, 1: return size
        case 2: return size * 0.6
        default: return size * 0.54
        }
    }

    /// Centers a circle at its spot, with a thin ring that separates it from the ones it overlaps.
    private func placed(at index: Int, @ViewBuilder content: () -> some View) -> some View {
        let spot = position(index)
        let reach = (size - diameter) / 2
        return content()
            .background {
                if circleCount > 1 {
                    Circle().fill(Color(.systemBackground)).padding(-1.5)
                }
            }
            .offset(x: spot.x * reach, y: spot.y * reach)
    }

    /// Direction from the center, from -1 to 1 on each axis.
    private func position(_ index: Int) -> CGPoint {
        let spots: [CGPoint]
        switch circleCount {
        case 0, 1: spots = [.zero]
        case 2: spots = [CGPoint(x: -1, y: -1), CGPoint(x: 1, y: 1)]
        case 3: spots = [CGPoint(x: 0, y: -1), CGPoint(x: -1, y: 0.8), CGPoint(x: 1, y: 0.8)]
        default: spots = [
            CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: -1, y: 1), CGPoint(x: 1, y: 1)
        ]
        }
        return spots[min(index, spots.count - 1)]
    }
}

/// In-memory cache of downloaded avatar images keyed by download URL. Each
/// uploaded photo gets a new object name (and therefore URL), so entries never
/// go stale; failures are not cached so a later appearance can retry.
@MainActor
final class AvatarImageCache {
    static let shared = AvatarImageCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    init() {
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func cachedImage(for url: String) -> UIImage? {
        cache.object(forKey: url as NSString)
    }

    func insert(_ image: UIImage, for url: String) {
        cache.setObject(image, forKey: url as NSString, cost: Self.cost(of: image))
    }

    func image(for url: String) async -> UIImage? {
        if let cached = cachedImage(for: url) { return cached }
        if let task = inFlight[url] { return await task.value }
        guard let remote = URL(string: url), remote.scheme == "https" else { return nil }
        let task = Task<UIImage?, Never> {
            guard let (data, response) = try? await URLSession.shared.data(from: remote),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return UIImage(data: data)
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            insert(image, for: url)
        }
        return image
    }

    private static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.scale * image.size.height * image.scale * 4)
    }
}
