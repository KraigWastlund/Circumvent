import Foundation
import Observation
import FirebaseFirestore

/// The birthdays and events on screen, live while that screen is open.
@Observable
final class EventList {
    /// Where events come from: a chat, or this person's own.
    private enum Source: Hashable {
        case chat(String)
        case personal

        var chatId: String? {
            if case .chat(let id) = self { return id }
            return nil
        }
    }

    private var eventsBySource: [Source: [FamilyEvent]] = [:]
    private var failedSources: Set<Source> = []
    private var listeners: [Source: ListenerRegistration] = [:]
    @ObservationIgnored private let repository = EventRepository()
    /// A change that couldn't be saved.
    var saveError: String?

    /// Everything loaded, with copies of profile entries. See `FamilyEvent.shown`.
    var events: [FamilyEvent] { eventsBySource.values.flatMap { $0 } }

    var isLoading: Bool {
        listeners.keys.contains { eventsBySource[$0] == nil && !failedSources.contains($0) }
    }

    var hasLoadError: Bool { !failedSources.isEmpty }

    /// Listens to these chats, and to this person's own events.
    func start(uid: String, chatIds: [String]) {
        let wanted = Set(chatIds.map(Source.chat) + [.personal])
        for source in Set(listeners.keys).subtracting(wanted) {
            listeners.removeValue(forKey: source)?.remove()
            eventsBySource[source] = nil
            failedSources.remove(source)
        }
        for source in wanted where listeners[source] == nil {
            listeners[source] = repository.listen(chatId: source.chatId, uid: uid) { [weak self] events in
                guard let self, self.listeners[source] != nil else { return }
                if let events {
                    self.eventsBySource[source] = events
                    self.failedSources.remove(source)
                } else {
                    self.failedSources.insert(source)
                }
            }
        }
    }

    func stop() {
        listeners.values.forEach { $0.remove() }
        listeners = [:]
        // Failed listeners don't come back by themselves; the next start tries again.
        failedSources = []
    }

    /// Doesn't wait for the server: the listeners show the change right away, also offline.
    func save(_ draft: FamilyEventDraft, replacing original: FamilyEvent?, uid: String) {
        let event = draft.event(id: original?.id ?? repository.newEventId(), uid: uid, replacing: original)
        run("Couldn't save “\(event.title)”.") { [repository] in
            if let original {
                try await repository.update(event, replacing: original, uid: uid)
            } else {
                try await repository.add(event, uid: uid)
            }
        }
    }

    func delete(_ event: FamilyEvent, uid: String) {
        run("Couldn't delete “\(event.title)”.") { [repository] in
            try await repository.delete(event, uid: uid)
        }
    }

    private func run(_ failure: String, _ operation: @escaping () async throws -> Void) {
        saveError = nil
        Task { @MainActor in
            do {
                try await operation()
            } catch {
                saveError = "\(failure) \(error.localizedDescription)"
            }
        }
    }
}
