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

/// Profile color: the system color picker for any color, plus the presets as quick picks.
struct ProfileColorPicker: View {
    @Binding var hex: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ColorPicker("Profile color", selection: color, supportsOpacity: false)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(AvatarPalette.colors.enumerated()), id: \.element) { index, preset in
                        let isSelected = preset.caseInsensitiveCompare(hex) == .orderedSame
                        Circle()
                            .fill(AvatarPalette.color(from: preset))
                            .frame(width: 28, height: 28)
                            .overlay {
                                if isSelected {
                                    Circle().strokeBorder(.primary, lineWidth: 2)
                                }
                            }
                            .onTapGesture { hex = preset }
                            .accessibilityElement()
                            .accessibilityLabel("Preset color \(index + 1)")
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction { hex = preset }
                    }
                }
            }
        }
    }

    private var color: Binding<Color> {
        Binding(
            get: { AvatarPalette.color(from: hex) },
            set: { if let picked = AvatarPalette.hex(from: $0) { hex = picked } }
        )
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
/// A picked or captured photo is shown on a crop screen where the user zooms and
/// positions it inside a circle; the confirmed crop is processed (square, ≤512 px
/// JPEG) before being handed back. Cancelling the crop hands back nothing.
struct ProfilePhotoMenu: View {
    var hasPhoto: Bool
    var isBusy: Bool = false
    let onPicked: (ProcessedImage) -> Void
    let onRemove: () -> Void
    let onError: (String) -> Void

    @State private var pickerItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    /// Camera shot waiting for the camera cover to finish dismissing.
    @State private var capturedImage: UIImage?
    @State private var cropSource: CropSource?
    @State private var isPreparing = false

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
            Text(isBusy || isPreparing ? "Updating photo…" : (hasPhoto ? "Change photo" : "Add photo"))
                .font(.subheadline.weight(.medium))
        }
        .disabled(isBusy || isPreparing)
        .photosPicker(isPresented: $showLibrary, selection: $pickerItem, matching: .images)
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            pickerItem = nil
            Task { await loadPicked(item) }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            // Present the crop screen only once the camera is fully gone.
            guard let image = capturedImage else { return }
            capturedImage = nil
            Task { await prepareCrop(cameraImage: image) }
        }) {
            CameraPicker { image in
                capturedImage = image
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $cropSource) { source in
            ProfilePhotoCropView(
                image: source.image,
                onCancel: { cropSource = nil },
                onConfirm: { rect in
                    cropSource = nil
                    Task { await finishCrop(source.image, rect: rect) }
                }
            )
        }
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        isPreparing = true
        defer { isPreparing = false }
        let started = Date()
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                onError(MediaError.unreadable.localizedDescription)
                return
            }
            let image = try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.decodeForCropping(from: data)
            }.value
            // The library picker may still be animating away; presenting a cover
            // mid-dismissal can be dropped, so give it a moment.
            let remaining = 0.6 - Date().timeIntervalSince(started)
            if remaining > 0 {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            }
            cropSource = CropSource(image: image)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func prepareCrop(cameraImage: UIImage) async {
        // jpegData keeps the capture orientation in EXIF; decodeForCropping applies it.
        guard let data = cameraImage.jpegData(compressionQuality: 0.95) else {
            onError(MediaError.unreadable.localizedDescription)
            return
        }
        isPreparing = true
        defer { isPreparing = false }
        do {
            let image = try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.decodeForCropping(from: data)
            }.value
            cropSource = CropSource(image: image)
        } catch {
            onError(error.localizedDescription)
        }
    }

    private func finishCrop(_ image: CGImage, rect: CGRect) async {
        isPreparing = true
        defer { isPreparing = false }
        do {
            let processed = try await Task.detached(priority: .userInitiated) {
                try ImageProcessor.prepareAvatar(from: image, cropRect: rect)
            }.value
            onPicked(processed)
        } catch {
            onError(error.localizedDescription)
        }
    }
}

/// An oriented, downscaled photo waiting on the crop screen.
private struct CropSource: Identifiable {
    let id = UUID()
    let image: CGImage
}

/// Full-screen "Move and Scale" step: pinch to zoom and drag to position the
/// photo inside a circular outline. The photo always covers the circle; the area
/// outside it is dimmed. Reports the chosen square in image pixel coordinates.
struct ProfilePhotoCropView: View {
    let image: CGImage
    let onCancel: () -> Void
    let onConfirm: (CGRect) -> Void

    /// How far past "just fills the circle" the user can zoom in.
    private static let maxZoom: CGFloat = 4

    @State private var zoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseZoom: CGFloat = 1
    @State private var baseOffset: CGSize = .zero
    /// Circle diameter (points) from the latest layout, for the confirm button.
    @State private var cropDiameter: CGFloat = 1

    private var imageSize: CGSize {
        CGSize(width: image.width, height: image.height)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Move and Scale")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.vertical, 16)
            GeometryReader { geo in
                let diameter = max(1, min(geo.size.width, geo.size.height) - 32)
                let scale = displayScale(diameter: diameter)
                ZStack {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .frame(width: imageSize.width * scale, height: imageSize.height * scale)
                        .offset(offset)
                    CircleCutout(diameter: diameter)
                        .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)
                    Circle()
                        .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                        .frame(width: diameter, height: diameter)
                        .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .clipped()
                .gesture(
                    MagnifyGesture()
                        .simultaneously(with: DragGesture())
                        .onChanged { value in
                            let magnification = value.first?.magnification ?? 1
                            let translation = value.second?.translation ?? .zero
                            let newZoom = min(max(baseZoom * magnification, 1), Self.maxZoom)
                            // Zoom about the circle's center, then apply the drag.
                            let ratio = newZoom / baseZoom
                            zoom = newZoom
                            offset = clamped(
                                CGSize(
                                    width: baseOffset.width * ratio + translation.width,
                                    height: baseOffset.height * ratio + translation.height
                                ),
                                diameter: diameter,
                                zoom: newZoom
                            )
                        }
                        .onEnded { _ in
                            baseZoom = zoom
                            baseOffset = offset
                        }
                )
                .accessibilityElement()
                .accessibilityLabel("Photo crop area. Pinch to zoom, drag to move.")
                .onAppear { cropDiameter = diameter }
                .onChange(of: diameter) { _, newValue in
                    cropDiameter = newValue
                    offset = clamped(offset, diameter: newValue)
                    baseOffset = offset
                }
            }
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Use Photo") {
                    onConfirm(cropRect(diameter: cropDiameter))
                }
                .fontWeight(.semibold)
            }
            .font(.body)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .statusBarHidden()
    }

    /// Points per image pixel: at zoom 1 the image's short side equals the circle.
    private func displayScale(diameter: CGFloat, zoom: CGFloat? = nil) -> CGFloat {
        let shortest = max(1, min(imageSize.width, imageSize.height))
        return diameter / shortest * (zoom ?? self.zoom)
    }

    /// Keeps the image edges outside the circle so no gap ever shows inside it.
    private func clamped(_ proposed: CGSize, diameter: CGFloat, zoom: CGFloat? = nil) -> CGSize {
        let scale = displayScale(diameter: diameter, zoom: zoom)
        let maxX = max(0, (imageSize.width * scale - diameter) / 2)
        let maxY = max(0, (imageSize.height * scale - diameter) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    /// The square inside the circle, in image pixel coordinates.
    private func cropRect(diameter: CGFloat) -> CGRect {
        let scale = displayScale(diameter: diameter)
        let shortest = min(imageSize.width, imageSize.height)
        let side = min(shortest, (diameter / scale).rounded())
        let centerX = imageSize.width / 2 - offset.width / scale
        let centerY = imageSize.height / 2 - offset.height / scale
        let x = min(max((centerX - side / 2).rounded(), 0), imageSize.width - side)
        let y = min(max((centerY - side / 2).rounded(), 0), imageSize.height - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }
}

/// A full-rect shape with a centered circular hole (fill with even-odd).
private struct CircleCutout: Shape {
    let diameter: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addEllipse(in: CGRect(
            x: rect.midX - diameter / 2,
            y: rect.midY - diameter / 2,
            width: diameter,
            height: diameter
        ))
        return path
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
