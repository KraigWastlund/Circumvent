import SwiftUI

/// Links opened from the thread, as a sheet.
struct LinksSheet: View {
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: LinksPlay

    init(
        play: LinksPlay, followed: FollowedGame?, uid: String, name: @escaping (String) -> String?,
        listenToCard: @escaping (@escaping (Message?) -> Void) -> () -> Void
    ) {
        _play = State(wrappedValue: play)
        self.followed = followed
        self.uid = uid
        self.name = name
        self.listenToCard = listenToCard
    }

    /// Someone who left in the middle goes on without tapping Play again.
    private var isGoingOn: Bool {
        guard let followed, let game = followed.game else { return false }
        return game.playerIds.contains(uid) && !followed.canReadResults(uid)
    }

    var body: some View {
        NavigationStack {
            LinksScreen(
                content: LinksContent(session: play.session, followed: followed, uid: uid, name: name),
                onPlay: play.play,
                onToggle: play.toggle,
                onShuffle: play.shuffle,
                onDeselectAll: play.deselectAll,
                onSubmit: play.submit
            )
            .navigationTitle(Links.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The tries are kept, so closing never needs a question.
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .alert("This game was deleted", isPresented: .constant(play.session.isDeleted)) {
            Button("OK") { dismiss() }
        }
        .onAppear { play.followCard(listenToCard) }
        .onDisappear { play.stopFollowingCard() }
        .onChange(of: isGoingOn, initial: true) { _, isGoingOn in
            if isGoingOn { play.play() }
        }
    }
}

/// Every state of the game screen, from plain values.
struct LinksScreen: View {
    let content: LinksContent
    var onPlay: () -> Void = {}
    var onToggle: (String) -> Void = { _ in }
    var onShuffle: () -> Void = {}
    var onDeselectAll: () -> Void = {}
    var onSubmit: () -> Void = {}

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                LinksReadyView(ready: ready, onPlay: onPlay)
            case .playing(let board):
                LinksPlayingView(
                    board: board, onToggle: onToggle, onShuffle: onShuffle,
                    onDeselectAll: onDeselectAll, onSubmit: onSubmit
                )
            case .results(let results):
                LinksResultsView(results: results)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.links.symbol)
            }
        }
        .appScreenBackground()
    }
}

private struct LinksReadyView: View {
    let ready: LinksContent.Ready
    let onPlay: () -> Void

    var body: some View {
        GamePage {
            VStack(alignment: .leading, spacing: 12) {
                if let notice = ready.notice {
                    Label(notice, systemImage: "calendar")
                }
                Text(ready.played)
                    .font(.title2.bold())
                if ready.canPlay {
                    Text("Sort 16 words into \(Links.groupCount) groups of \(Links.groupSize) that have something in common. Some words seem to fit more than one group. Everyone in this chat gets the same words.")
                    legend(.yellow, "The easiest group")
                    legend(.green, "A bit harder")
                    legend(.blue, "Tricky")
                    legend(.purple, "The trickiest, often with a play on words")
                    Text("Tap \(Links.groupSize) words, then Submit. Your game ends with \(Links.maxMistakes) mistakes. Most groups win, then fewest mistakes, then the fastest time.")
                    Text("The time starts when you tap Play and doesn't stop, even if you close the game.")
                        .fontWeight(.semibold)
                    Text("The game stays open for a day. You see how everyone did once you have finished.")
                } else {
                    Text("This game is full. You can see the results when it ends.")
                }
                if let errorText = ready.errorText {
                    Text(errorText)
                        .foregroundStyle(.red)
                }
            }
        } footer: {
            if ready.canPlay {
                GameButton(title: ready.isJoining ? "Opening…" : ready.action, action: onPlay)
                    .disabled(ready.isJoining)
            }
        }
    }

    private func legend(_ level: LinksLevel, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(level.fill)
                .frame(width: 26, height: 26)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(level.name): \(text)")
    }
}

// MARK: - Groups

extension LinksLevel {
    /// The same in light and dark mode, and on Android. Dark text is readable on all of them.
    var fill: Color {
        switch self {
        case .yellow: return Color(red: 243 / 255, green: 211 / 255, blue: 91 / 255)
        case .green: return Color(red: 155 / 255, green: 196 / 255, blue: 92 / 255)
        case .blue: return Color(red: 169 / 255, green: 193 / 255, blue: 238 / 255)
        case .purple: return Color(red: 197 / 255, green: 155 / 255, blue: 220 / 255)
        }
    }
}

/// A group with its color, name and words, on the board and in the results.
private struct LinksGroupBar: View {
    let group: LinksGroup

    var body: some View {
        VStack(spacing: 2) {
            Text(group.name)
                .font(.subheadline.bold())
            Text(group.words.joined(separator: ", "))
                .font(.subheadline)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(Color.onAccentFill)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(group.level.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(group.level.name) group, \(group.name): \(group.words.joined(separator: ", "))")
    }
}

/// The colors of someone's tries in a row, first one first. Says nothing about the words.
struct LinksPatternStrip: View {
    let pattern: [String]

    var body: some View {
        // Seven tries is the most there can be, and a card in the thread is narrow.
        ViewThatFits(in: .horizontal) {
            strip(side: 10)
            strip(side: 8)
            strip(side: 6)
            strip(side: 4)
        }
    }

    private func strip(side: CGFloat) -> some View {
        HStack(spacing: side * 0.7) {
            ForEach(Array(pattern.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 1) {
                    ForEach(Array(LinksLevel.row(row).enumerated()), id: \.offset) { _, level in
                        RoundedRectangle(cornerRadius: side * 0.2, style: .continuous)
                            .fill(level.fill)
                            .frame(width: side, height: side)
                    }
                }
            }
        }
        .padding(4)
        // A bubble can have any color, also one of these four.
        .background(Color.onAccentFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

// MARK: - Playing

/// Always four rows: the groups that were found, then the words that are left. Words slide to
/// their new place.
private struct LinksGrid: View {
    private static let gap: CGFloat = 6

    let board: LinksContent.Board
    let onToggle: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let count = CGFloat(Links.groupSize)
            let width = max(0, (geometry.size.width - (count - 1) * Self.gap) / count)
            let height = max(0, (geometry.size.height - (count - 1) * Self.gap) / count)
            ZStack(alignment: .topLeading) {
                ForEach(Array(board.found.enumerated()), id: \.element.level) { row, group in
                    LinksGroupBar(group: group)
                        .frame(width: geometry.size.width, height: height)
                        .offset(y: CGFloat(row) * (height + Self.gap))
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
                }
                ForEach(Array(board.words.enumerated()), id: \.element) { index, word in
                    let row = board.found.count + index / Links.groupSize
                    tile(word, size: CGSize(width: width, height: height))
                        .offset(
                            x: CGFloat(index % Links.groupSize) * (width + Self.gap),
                            y: CGFloat(row) * (height + Self.gap)
                        )
                        .transition(.opacity)
                }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .snappy(duration: 0.4), value: board.words)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .snappy(duration: 0.4), value: board.found)
    }

    private func tile(_ word: String, size: CGSize) -> some View {
        let isSelected = board.selected.contains(word)
        let isShaking = isSelected && !reduceMotion
        return Button { onToggle(word) } label: {
            LinksWord(word: word, size: size)
        }
        .buttonStyle(LinksTileStyle(isSelected: isSelected))
        .disabled(!board.canSelect)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .keyframeAnimator(initialValue: 0.0, trigger: board.misses) { tile, x in
            tile.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(isShaking ? 8 : 0, duration: 0.06)
                LinearKeyframe(isShaking ? -8 : 0, duration: 0.1)
                LinearKeyframe(isShaking ? 5 : 0, duration: 0.09)
                LinearKeyframe(0, duration: 0.08)
            }
        }
    }
}

/// A word as large as its tile allows, without ever breaking in the middle.
private struct LinksWord: View {
    let word: String
    let size: CGSize

    @ScaledMetric(relativeTo: .body) private var largest: CGFloat = 17

    var body: some View {
        Text(word)
            .font(.system(size: fontSize, weight: .semibold))
            .multilineTextAlignment(.center)
            .lineLimit(lines)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
            .frame(width: size.width, height: size.height)
    }

    private var parts: [Substring] { word.split(separator: " ") }
    private var lines: Int { min(2, max(1, parts.count)) }

    private var fontSize: CGFloat {
        let font = UIFont.systemFont(ofSize: largest, weight: .semibold)
        let widest = parts.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        let byWidth = widest > 0 ? largest * 0.97 * (size.width - 8) / widest : largest
        let byHeight = (size.height - 4) / (1.25 * CGFloat(lines))
        return max(6, min(largest, byWidth, byHeight))
    }
}

private struct LinksTileStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .foregroundStyle(isSelected ? Color.appBackground : .primary)
            .background { shape.fill(isSelected ? Color.primary : Color.primary.opacity(0.12)) }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.12), value: isSelected)
            .hoverEffect(.highlight)
    }
}

private struct LinksPlayingView: View {
    let board: LinksContent.Board
    let onToggle: (String) -> Void
    let onShuffle: () -> Void
    let onDeselectAll: () -> Void
    let onSubmit: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // A phone on its side has no room for the buttons under the words.
        let isLow = verticalSizeClass == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            if !isLow { counters }
            LinksGrid(board: board, onToggle: onToggle)
                .frame(maxWidth: 600, maxHeight: 420)
            VStack(spacing: 10) {
                if isLow { counters }
                message
                HStack(spacing: 10) {
                    secondary("Shuffle", isEnabled: board.canSelect && !board.words.isEmpty, action: onShuffle)
                    secondary("Deselect All", isEnabled: board.canSelect && !board.selected.isEmpty, action: onDeselectAll)
                }
                GameButton(title: "Submit", action: onSubmit)
                    .disabled(!board.canSubmit)
            }
            .frame(maxWidth: isLow ? 280 : 600)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sensoryFeedback(.selection, trigger: board.selected)
        .sensoryFeedback(.error, trigger: board.misses)
        .sensoryFeedback(.success, trigger: board.found.count) { old, new in new == old + 1 }
        .onChange(of: board.message) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        .onChange(of: board.found) { old, found in
            guard found.count == old.count + 1, let group = found.last else { return }
            AccessibilityNotification.Announcement("\(group.level.name) group found: \(group.name)").post()
        }
    }

    private var counters: some View {
        HStack {
            HStack(spacing: 6) {
                Text("Mistakes left")
                ForEach(0..<Links.maxMistakes, id: \.self) { index in
                    Circle()
                        .fill(index < board.mistakesLeft ? Color.primary : Color.primary.opacity(0.18))
                        .frame(width: 10, height: 10)
                }
            }
            .animation(.easeOut(duration: 0.2), value: board.mistakesLeft)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Mistakes left")
            .accessibilityValue("\(board.mistakesLeft)")
            Spacer(minLength: 8)
            time
        }
        .font(.subheadline)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: 600)
    }

    private var time: some View {
        TimelineView(.periodic(from: board.startedAt, by: 1)) { context in
            // The timeline can be a hair early, which would show the same second twice.
            let seconds = board.finalSeconds ?? Int(context.date.timeIntervalSince(board.startedAt) + 0.05)
            Label(LinksText.time(seconds), systemImage: "clock")
                .monospacedDigit()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Time")
                .accessibilityValue(LinksText.spokenTime(max(0, seconds)))
        }
    }

    /// Keeps its place when empty, so the words never move.
    private var message: some View {
        ZStack {
            Text(board.message ?? " ")
                .font(.headline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityHidden(board.message == nil)
            if board.isSending { ProgressView() }
        }
        .frame(maxWidth: .infinity, minHeight: 28)
    }

    private func secondary(_ title: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .tint(.primary)
        .disabled(!isEnabled)
    }
}

// MARK: - Results

private struct LinksResultsView: View {
    let results: LinksContent.Results

    @ScaledMetric(relativeTo: .subheadline) private var barHeight: CGFloat = 60

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    if let notice = results.notice {
                        Label(notice, systemImage: "clock")
                    }
                    if let own = results.own {
                        Text(own)
                            .font(.title2.bold())
                    }
                    if let ownDetail = results.ownDetail {
                        Text(ownDetail)
                    }
                    Text(results.status)
                        .font(results.own == nil ? .title2.bold() : .body)
                }
                .fixedSize(horizontal: false, vertical: true)

                section("The Groups") {
                    VStack(spacing: 6) {
                        ForEach(results.groups, id: \.level) { group in
                            LinksGroupBar(group: group)
                                .frame(height: min(barHeight, 100))
                        }
                    }
                }
                if let shared = results.shared {
                    ShareLink(item: shared) {
                        Label("Share Result", systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.accentProminent)
                    .controlSize(.large)
                }
                if !results.scores.isEmpty {
                    section("Players") {
                        ForEach(results.scores) { player in
                            PlayerScoreList(scores: [player])
                                .modifier(GameResultPanel())
                        }
                    }
                }
            }
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding()
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}
