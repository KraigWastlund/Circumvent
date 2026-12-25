import AVFoundation
import UIKit
import UniformTypeIdentifiers

/// A photo or video just taken with the in-app camera, ready for `MediaOutbox.sendCapture`.
enum CameraCapture {
    case photo(UIImage)
    /// A recording in our temporary directory, owned by whoever holds the capture.
    case video(URL)
    /// A quick video message from `VideoMessageRecorder`, also a file of ours. It is small
    /// already, so this file itself is uploaded.
    case quickVideo(URL)

    /// The longest clip the camera records. Even very detailed footage of this length fits
    /// under the 50 MB video cap after `VideoProcessor` compresses it, so a recording can't
    /// turn out to be too large to send once it's over.
    static let maxVideoSeconds: TimeInterval = 60

    static let mediaTypes = [UTType.image.identifier, UTType.movie.identifier]

    var kind: MediaKind {
        switch self {
        case .photo: return .image
        case .video, .quickVideo: return .video
        }
    }

    /// Reads the camera's result. A video is moved to a file we own, because the camera's
    /// own temporary file isn't guaranteed to outlive the camera screen.
    static func from(_ info: [UIImagePickerController.InfoKey: Any]) -> CameraCapture? {
        if let movie = info[.mediaURL] as? URL {
            return adopt(movie: movie).map { .video($0) }
        }
        return (info[.originalImage] as? UIImage).map { .photo($0) }
    }

    /// Deletes the recording, if there is one.
    func removeFile() {
        switch self {
        case .photo: break
        case .video(let url), .quickVideo(let url): VideoProcessor.removeTemporaryFile(url)
        }
    }

    private static func adopt(movie: URL) -> URL? {
        let ext = movie.pathExtension.isEmpty ? "mov" : movie.pathExtension
        let owned = FileManager.default.temporaryDirectory
            .appendingPathComponent("circumvent-camera-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.moveItem(at: movie, to: owned)
            return owned
        } catch {
            return nil
        }
    }
}

enum CameraPermission {
    case granted
    case denied
    case undetermined

    static var current: CameraPermission {
        CameraPermission(AVCaptureDevice.authorizationStatus(for: .video))
    }

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .granted
        case .notDetermined: self = .undetermined
        default: self = .denied
        }
    }

    static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }
}
