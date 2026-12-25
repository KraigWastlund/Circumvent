import FirebaseFirestore
import SwiftUI

/// Finds the message that started the surprise (see `ChatSurprise`), however far back it is, and
/// keeps the lines that show now. Goes away with `ChatSurprise`.
///
/// It has a listener of its own, because the thread only loads its newest messages. Being live, it
/// also notices when that message is deleted or edited. Use from the main thread.
@Observable
final class ChatSurpriseWatch {
    /// The lines whose time has come, oldest first.
    private(set) var lines: [ChatSurprise.Line] = []

    @ObservationIgnored private let sentenceHash: UInt64
    @ObservationIgnored private var starts: [ChatSurprise.Start] = []
    @ObservationIgnored private var now: Int64 = 0
    @ObservationIgnored private var memberIds: [String] = []

    @ObservationIgnored private var listen: MessagePager.Listen?
    @ObservationIgnored private var listenerId = 0
    @ObservationIgnored private var cancel: (() -> Void)?
    /// The listener covers everything from this second on.
    @ObservationIgnored private var since = Int64.max
    /// The server has answered this listener. Before that the local copy can miss messages, and
    /// the wrong one of two could count.
    @ObservationIgnored private var isConfirmed = false

    init(sentenceHash: UInt64 = ChatSurprise.sentenceHash) {
        self.sentenceHash = sentenceHash
    }

    deinit { cancel?() }

    /// Starts listening, unless it already is.
    /// - Parameter isTestBuild: Reads nothing unless this is true: not in an App Store install, and
    ///   not while that isn't known yet.
    func start(isTestBuild: Bool?, now: Date = Date(), listen: @escaping MessagePager.Listen) {
        guard isTestBuild == true, self.listen == nil else { return }
        self.listen = listen
        startListener(since: min(since, ChatSurprise.seconds(now) - ChatSurprise.longest))
    }

    /// Stops listening. The lines stay, for when the thread comes back.
    func stop() {
        listen = nil
        listenerId += 1
        cancel?()
        cancel = nil
    }

    /// Call every second while the thread is open.
    func tick(now: Date, memberIds: [String]) {
        self.now = ChatSurprise.seconds(now)
        self.memberIds = memberIds
        updateLines()
    }

    private func startListener(since: Int64) {
        guard let listen else { return }
        cancel?()
        cancel = nil
        self.since = since
        isConfirmed = false
        listenerId += 1
        let id = listenerId
        // The ID only matters between messages of the same moment.
        let first = MessageCursor(id: "0", createdAt: Timestamp(seconds: since, nanoseconds: 0))
        let cancel = listen(.from(first)) { [weak self] snapshot in
            guard let self, self.listenerId == id else { return }
            self.messagesChanged(snapshot)
        }
        // The first snapshot may already have replaced this listener.
        if listenerId == id { self.cancel = cancel } else { cancel() }
    }

    private func messagesChanged(_ snapshot: MessagePageSnapshot) {
        guard isConfirmed || !snapshot.isFromCache else { return }
        isConfirmed = true
        let first = snapshot.messages.first { ChatSurprise.isSentence($0, sentenceHash: sentenceHash) }
        if let first, ChatSurprise.seconds(first.createdAt) - ChatSurprise.longest < since {
            // It doesn't count if it was sent while the lines of an even earlier one showed.
            starts = []
            updateLines()
            startListener(since: ChatSurprise.seconds(first.createdAt) - ChatSurprise.longest)
            return
        }
        starts = ChatSurprise.starts(in: snapshot.messages, sentenceHash: sentenceHash)
        updateLines()
    }

    private func updateLines() {
        let shown = ChatSurprise.shownLines(starts: starts, memberIds: memberIds, now: now)
        // Every change updates the whole thread.
        if shown != lines { lines = shown }
    }
}

/// A row of the thread, with its day's date line above it when `day` is set, the "Unread" line, and
/// the surprise lines that came after it. They are one row to the list, so scrolling to a message
/// and auto-scroll see them together.
struct ThreadRow<Row: View>: View {
    let day: Date?
    let isFirstUnread: Bool
    let lines: [ChatSurprise.Line]
    /// IDs of the lines that get a date line, among others.
    let dayStarts: Set<String>
    let names: [String: String]
    /// Moves on when the day changes, so "Today" turns over at midnight.
    let now: Date
    let spacing: CGFloat
    @ViewBuilder let row: Row

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let day { dayDivider(day) }
            if isFirstUnread { UnreadDividerRow() }
            row
            ForEach(lines) { line in
                if dayStarts.contains(line.id) { dayDivider(line.date) }
                SystemMessageRow(text: line.text(names: names))
                    .sentTime(nil, spoken: nil)
            }
        }
    }

    private func dayDivider(_ day: Date) -> some View {
        DayDividerRow(title: RelativeTimestamp.dayTitle(for: day, now: now))
    }
}
