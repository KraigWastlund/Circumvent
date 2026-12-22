import SwiftUI
import PhotosUI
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
                .foregroundStyle(.white)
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

/// "Choose / take / remove photo" controls shared by profile setup and Settings.
/// Picked images are processed (square, ≤512 px JPEG) before being handed back.
struct ProfilePhotoMenu: View {
    var hasPhoto: Bool
    var isBusy: Bool = false
    let onPicked: (ProcessedImage) -> Void
    let onRemove: () -> Void
    let onError: (String) -> Void

    @State private var pickerItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        Menu {
            Button {
                showLibrary = true
            } label: {
                Label("Choose Photo", systemImage: "photo.on.rectangle")
            }
            if cameraAvailable {
                Button {
                    showCamera = true
                } label: {
                    Label("Take Photo", systemImage: "camera")
                }
            }
            if hasPhoto {
                Button(role: .destructive, action: onRemove) {
                    Label("Remove Photo", systemImage: "trash")
                }
            }
        } label: {
            Text(isBusy ? "Updating photo…" : (hasPhoto ? "Change photo" : "Add photo"))
                .font(.subheadline.weight(.medium))
        }
        .disabled(isBusy)
        .photosPicker(isPresented: $showLibrary, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            Task { await loadPicked(item) }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                guard let image else { return }
                Task { await process(cameraImage: image) }
            }
            .ignoresSafeArea()
        }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                onError(MediaError.unreadable.localizedDescription)
                return
            }
            let processed = try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.prepareAvatar(from: data)
            }.value
            onPicked(processed)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func process(cameraImage: UIImage) async {
        guard let data = cameraImage.jpegData(compressionQuality: 0.95) else {
            onError(MediaError.unreadable.localizedDescription)
            return
        }
        do {
            let processed = try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.prepareAvatar(from: data)
            }.value
            onPicked(processed)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

/// Minimal UIImagePickerController wrapper for taking a photo with the camera.
struct CameraPicker: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onFinish: onFinish)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void

        init(onFinish: @escaping (UIImage?) -> Void) {
            self.onFinish = onFinish
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }
    }
}
