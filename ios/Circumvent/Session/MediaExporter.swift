import Foundation
import Observation
import Photos

/// Saves the photo or video open in the full-screen viewer to the photo library, or gets it
/// ready for the share sheet. Each file is downloaded once and removed when the viewer closes.
@MainActor
@Observable
final class MediaExporter {
    enum Activity: Equatable {
        case saving, preparingShare
    }

    enum Problem: Equatable {
        case savingNotAllowed
        case saveFailed(MediaKind)
        case downloadFailed(MediaKind)

        var title: String {
            switch self {
            case .savingNotAllowed: return "Photos Access Needed"
            case .saveFailed(let kind): return "Couldn't Save \(kind.previewText)"
            case .downloadFailed(let kind): return "Couldn't Download \(kind.previewText)"
            }
        }

        var message: String {
            switch self {
            case .savingNotAllowed:
                return "To save photos and videos, allow Yak Yak to add to Photos in Settings."
            case .saveFailed(let kind):
                return "The \(kind.noun) wasn't saved to your photo library. Make sure your phone has free space and try again."
            case .downloadFailed(let kind):
                return "Check your connection and try again. The \(kind.noun) may also have been deleted."
            }
        }
    }

    struct SharedFile: Identifiable, Equatable {
        let url: URL
        var id: URL { url }
    }

    private(set) var activity: Activity?
    /// The photo or video `activity` and `didSave` are about.
    private(set) var target: MediaViewerTarget?
    /// Briefly true after a save, for the checkmark on the Save button.
    private(set) var didSave = false
    var problem: Problem?
    /// Set when the file is ready; the viewer shows the share sheet for it.
    var sharedFile: SharedFile?

    @ObservationIgnored private let requestAccess: () async -> Bool
    @ObservationIgnored private let download: (MediaViewerTarget, URL) async throws -> Void
    @ObservationIgnored private let addToLibrary: (URL, MediaKind) async throws -> Void
    @ObservationIgnored private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var isShareCancelled = false

    init(
        requestAccess: @escaping () async -> Bool = PhotoLibrarySaver.requestAccess,
        download: @escaping (MediaViewerTarget, URL) async throws -> Void = { try await MediaRepository().download($0, to: $1) },
        addToLibrary: @escaping (URL, MediaKind) async throws -> Void = PhotoLibrarySaver.add
    ) {
        self.requestAccess = requestAccess
        self.download = download
        self.addToLibrary = addToLibrary
    }

    /// Keeps going if the viewer is closed partway, so a tapped Save is not lost.
    func save(_ target: MediaViewerTarget) async {
        guard activity == nil, !isClosed else { return }
        activity = .saving
        self.target = target
        didSave = false
        defer { finish() }
        guard await requestAccess() else {
            problem = .savingNotAllowed
            return
        }
        guard let file = await localFile(for: target) else { return }
        do {
            try await addToLibrary(file, target.kind)
            didSave = true
        } catch {
            problem = .saveFailed(target.kind)
        }
    }

    func share(_ target: MediaViewerTarget) async {
        guard activity == nil, !isClosed else { return }
        activity = .preparingShare
        self.target = target
        didSave = false
        isShareCancelled = false
        defer { finish() }
        guard let file = await localFile(for: target), !isClosed, !isShareCancelled else { return }
        sharedFile = SharedFile(url: file)
    }

    /// Another photo is on screen, so the share sheet for this one would be a surprise.
    func cancelShare() {
        isShareCancelled = true
    }

    func clearSavedMark() {
        didSave = false
    }

    /// The viewer went away. The file stays until any save in progress is done with it.
    func close() {
        isClosed = true
        if activity == nil { removeFiles() }
    }

    private func finish() {
        activity = nil
        if isClosed { removeFiles() }
    }

    private func removeFiles() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Downloads to a readable file name, since share targets such as Files and Mail show it.
    private func localFile(for target: MediaViewerTarget) async -> URL? {
        let kind = target.kind
        // A folder for each, because all photos have the same file name.
        let folder = folder.appendingPathComponent(target.id.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
        let file = folder.appendingPathComponent("Yak Yak \(kind.previewText).\(target.fileExtension)")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await download(target, file)
            return file
        } catch {
            problem = .downloadFailed(kind)
            return nil
        }
    }
}

/// Adds files to the photo library with add-only access; the app never reads the library.
enum PhotoLibrarySaver {
    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return status == .authorized || status == .limited
    }

    static func add(_ file: URL, kind: MediaKind) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset()
                .addResource(with: kind == .video ? .video : .photo, fileURL: file, options: nil)
        }
    }
}

extension MediaRepository {
    /// Downloads the photo or video open in the full-screen viewer to `file`.
    func download(_ target: MediaViewerTarget, to file: URL) async throws {
        switch target {
        case .image(let path, _):
            try await data(path: path).write(to: file, options: .atomic)
        case .video(let path, _):
            let (temporary, response) = try await URLSession.shared.download(from: downloadURL(path: path))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? FileManager.default.removeItem(at: temporary)
                throw URLError(.badServerResponse)
            }
            try FileManager.default.moveItem(at: temporary, to: file)
        }
    }
}
