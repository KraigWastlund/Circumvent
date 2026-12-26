import Foundation
import Observation

/// Saves photos and videos to the photo library from the button beside them in a chat. One for
/// the whole app, so a tapped save goes on, and still shows, after scrolling or leaving the chat.
@MainActor
@Observable
final class MediaQuickSaver {
    enum Phase: Equatable {
        case saving, saved
    }

    static let shared = MediaQuickSaver()

    /// By `MediaViewerTarget.id`. Nothing for what can be saved now.
    private(set) var phases: [String: Phase] = [:]
    var problem: MediaExporter.Problem?

    @ObservationIgnored private let makeExporter: @MainActor () -> MediaExporter
    /// How long the checkmark shows.
    @ObservationIgnored private let savedDuration: Duration

    init(
        savedDuration: Duration = .seconds(1.8),
        makeExporter: @escaping @MainActor () -> MediaExporter = { MediaExporter() }
    ) {
        self.savedDuration = savedDuration
        self.makeExporter = makeExporter
    }

    /// Does nothing while the same file is being saved, or was a moment ago.
    @discardableResult
    func save(_ target: MediaViewerTarget) -> Task<Void, Never>? {
        guard phases[target.id] == nil else { return nil }
        phases[target.id] = .saving
        return Task {
            let exporter = makeExporter()
            await exporter.save(target)
            exporter.close()
            if exporter.didSave {
                phases[target.id] = .saved
                try? await Task.sleep(for: savedDuration)
            } else {
                problem = exporter.problem
            }
            phases[target.id] = nil
        }
    }
}
