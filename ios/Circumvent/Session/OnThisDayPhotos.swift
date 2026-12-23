import Foundation
import Observation

/// Where the photos come from; `ChatRepository`, or a fake in tests.
protocol OnThisDaySource {
    /// Listens to the messages sent in `window`. Calls back on the main thread. Returns how to stop.
    func listenToMessages(
        in window: OnThisDay.Window,
        onChange: @escaping (Result<(messages: [Message], isFromCache: Bool), Error>) -> Void
    ) -> () -> Void
}

/// Keeps the "On This Day" photos current: photos deleted meanwhile disappear, and so do
/// those of chats the user is no longer in.
@MainActor
@Observable
final class OnThisDayPhotos {
    private var photosByWindow: [OnThisDay.Window: [Message]] = [:]

    @ObservationIgnored private var uid: String?
    @ObservationIgnored private var listeners: [OnThisDay.Window: () -> Void] = [:]
    /// Tells a window's current listener from an earlier one.
    @ObservationIgnored private var listenerIds: [OnThisDay.Window: Int] = [:]
    @ObservationIgnored private var listenerCount = 0
    @ObservationIgnored private let source: OnThisDaySource

    init(source: OnThisDaySource = ChatRepository()) {
        self.source = source
    }

    /// Newest first, without photos from people the user blocked.
    func photos(blockedUids: [String]) -> [Message] {
        ChatAlbum.items(from: photosByWindow.values.flatMap { $0 })
            .filter { !blockedUids.contains($0.senderId) }
    }

    /// Call when the chats or the day change. Also tries again what failed before.
    func update(
        uid: String?, chats: [Chat], now: Date = Date(), calendar: Calendar = OnThisDay.calendar
    ) {
        if self.uid != uid {
            stop()
            photosByWindow = [:]
            self.uid = uid
        }
        let windows = uid == nil ? [] : OnThisDay.windows(for: chats, now: now, calendar: calendar)
        for window in Set(listeners.keys).subtracting(windows) { stopListening(window) }
        for window in Set(photosByWindow.keys).subtracting(windows) { photosByWindow[window] = nil }
        for window in windows where listeners[window] == nil { listen(window) }
    }

    /// Stops listening. The photos stay, for when the screen comes back.
    func stop() {
        for window in Array(listeners.keys) { stopListening(window) }
    }

    private func listen(_ window: OnThisDay.Window) {
        listenerCount += 1
        let id = listenerCount
        listenerIds[window] = id
        let stop = source.listenToMessages(in: window) { [weak self] result in
            MainActor.assumeIsolated {
                guard let self, self.listenerIds[window] == id else { return }
                self.received(result, window: window)
            }
        }
        // An error may already have ended it.
        if listenerIds[window] == id { listeners[window] = stop } else { stop() }
    }

    private func received(
        _ result: Result<(messages: [Message], isFromCache: Bool), Error>, window: OnThisDay.Window
    ) {
        guard case .success(let snapshot) = result else {
            stopListening(window)
            photosByWindow[window] = nil
            return
        }
        var photos = OnThisDay.photos(in: snapshot.messages)
        if snapshot.isFromCache {
            // This phone's copy can miss that a photo was deleted, so it can only take photos
            // away; the server's answer adds them.
            let shown = Set((photosByWindow[window] ?? []).map(\.id))
            photos.removeAll { !shown.contains($0.id) }
        }
        let new = photos.isEmpty ? nil : photos
        if photosByWindow[window] != new { photosByWindow[window] = new }
    }

    private func stopListening(_ window: OnThisDay.Window) {
        listenerIds[window] = nil
        listeners.removeValue(forKey: window)?()
    }
}
