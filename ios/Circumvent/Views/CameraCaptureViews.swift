import PhotosUI
import SwiftUI
import UIKit

/// The composer's photo button: pick from the library, or take a photo or video now.
struct AttachmentButton: View {
    /// Shared with the thread, which holds back voice auto-play while the camera is open.
    @Binding var showCamera: Bool
    let onPicked: ([PhotosPickerItem]) -> Void
    let onCaptured: (CameraCapture) -> Void
    let onError: (String) -> Void

    @Environment(\.openURL) private var openURL
    @State private var showLibrary = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCameraDenied = false

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        Menu {
            Button {
                showLibrary = true
            } label: {
                Label("Photo Library", systemImage: "photo.on.rectangle")
            }
            if cameraAvailable {
                Button(action: openCamera) {
                    Label("Take Photo or Video", systemImage: "camera")
                }
            }
        } label: {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 22))
                .frame(width: 32, height: 36)
        }
        .accessibilityLabel("Add photo or video")
        .photosPicker(
            isPresented: $showLibrary,
            selection: $pickerItems,
            maxSelectionCount: 10,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            pickerItems = []
            onPicked(items)
        }
        .fullScreenCover(isPresented: $showCamera) {
            MessageCameraPicker(
                onCapture: { capture in
                    showCamera = false
                    if let capture {
                        onCaptured(capture)
                    } else {
                        onError(MediaError.unreadable.localizedDescription)
                    }
                },
                onCancel: { showCamera = false }
            )
            .ignoresSafeArea()
        }
        .alert("Camera Access Needed", isPresented: $showCameraDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To take photos and videos, allow Yak Yak to use the camera in Settings.")
        }
    }

    /// Asks for the camera first: without access the camera screen is just black.
    private func openCamera() {
        switch CameraPermission.current {
        case .granted:
            presentCamera()
        case .denied:
            showCameraDenied = true
        case .undetermined:
            Task {
                if await CameraPermission.request() {
                    presentCamera()
                } else {
                    showCameraDenied = true
                }
            }
        }
    }

    private func presentCamera() {
        // A playing voice message would end up in the video.
        VoicePlayer.shared.pause()
        showCamera = true
    }
}

/// The system camera with its Photo / Video switch and its Retake / Use review step.
/// `onCapture` gets nil if the result couldn't be read.
private struct MessageCameraPicker: UIViewControllerRepresentable {
    let onCapture: (CameraCapture?) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        // Assigning a type the device doesn't offer raises an exception.
        let available = UIImagePickerController.availableMediaTypes(for: .camera) ?? []
        let types = CameraCapture.mediaTypes.filter(available.contains)
        if !types.isEmpty { picker.mediaTypes = types }
        picker.videoQuality = .typeHigh
        picker.videoMaximumDuration = CameraCapture.maxVideoSeconds
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCapture: (CameraCapture?) -> Void
        private let onCancel: () -> Void

        init(onCapture: @escaping (CameraCapture?) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            onCapture(CameraCapture.from(info))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
