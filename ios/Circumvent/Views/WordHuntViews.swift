import SwiftUI

/// Word Hunt opened from the thread. It covers the screen, so swiping down over the letters can't
/// pull a sheet away. Closing it doesn't stop the time.
struct WordHuntCover: View {
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: WordHuntPlay

    init(
        play: WordHuntPlay, followed: FollowedGame?, uid: String, name: @escaping (String) -> String?,
        listenToCard: @escaping (@escaping (Message?) -> Void) -> () -> Void
    ) {
        _play = State(wrappedValue: play)
        self.followed = followed
        self.uid = uid
        self.name = name
        self.listenToCard = listenToCard
    }

    /// Someone whose time already runs goes on without tapping Play again.
    private var isGoingOn: Bool {
        guard let followed, let game = followed.game else { return false }
        return game.playerIds.contains(uid) && !followed.canReadResults(uid)
    }

    var body: some View {
        NavigationStack {
            WordHuntScreen(
                content: WordHuntContent(play: play, followed: followed, uid: uid, name: name), play: play
            )
            .navigationTitle(WordHunt.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .alert("This game was deleted", isPresented: .constant(play.isDeleted)) {
            Button("OK") { dismiss() }
        }
        .onAppear { play.followCard(listenToCard) }
        .onDisappear { play.stopFollowingCard() }
        .onChange(of: isGoingOn, initial: true) { _, isGoingOn in
            if isGoingOn { play.play() }
        }
        .onChange(of: followed?.hasPlayed(uid) == true, initial: true) { _, hasPlayed in
            if hasPlayed { play.loadOwnResult() }
        }
    }
}

/// Every state of the game screen.
struct WordHuntScreen: View {
    let content: WordHuntContent
    let play: WordHuntPlay

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                WordHuntReadyView(ready: ready, onPlay: play.play)
            case .hunting:
                if let grid = play.grid { HuntingView(play: play, grid: grid) }
            case .sending:
                ProgressView("Time's up! Sending your words…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .sendFailed(let message):
                ContentUnavailableView {
                    Label("Your Words Weren't Sent", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\(message) Your words are kept on this device.")
                        .foregroundStyle(Color.smallPrint)
                } actions: {
                    Button("Try Again", action: play.retrySending)
                        .buttonStyle(.accentProminent)
                }
            case .results(let results):
                WordHuntResultsView(results: results)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.wordHunt.symbol)
            }
        }
        .appScreenBackground()
        .sensoryFeedback(trigger: play.phase) { old, new in
            switch (old, new) {
            case (.hunting, .sending): return .impact(weight: .heavy)
            case (.sending, .results): return .success
            default: return nil
            }
        }
    }
}

private struct WordHuntReadyView: View {
    let ready: WordHuntContent.Ready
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
                    Text("Everyone in this chat gets the same 16 letters. You have \(WordHunt.seconds) seconds to find as many words as you can, and the game stays open for a day.")
                    Text("Swipe from letter to neighboring letter, also diagonally. Or tap them one by one, and the last one twice. A word has \(WordHunt.minWordLength) letters or more and uses each tile once.")
                    Text("Long words score a lot more: 100 points for 3 letters, 400 for 4, and up to 2,200 for 8 or more.")
                    Text("The time starts when you tap Play and doesn't stop, even if you close the game.")
                        .fontWeight(.semibold)
                    Text("You see everyone's scores once you're done.")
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
                GameButton(title: ready.isJoining ? "Starting…" : ready.action, action: onPlay)
                    .disabled(ready.isJoining)
            }
        }
    }
}

// MARK: - Playing

extension HuntVerdict {
    /// What a word looks like while the finger is on it.
    fileprivate var fill: Color {
        switch self {
        case .found: return WordMark.correct.fill
        case .repeated: return WordMark.present.fill
        case .tooShort, .notAWord: return .accentFill
        }
    }

    fileprivate var letterColor: Color {
        switch self {
        case .found: return WordMark.correct.letterColor
        case .repeated: return WordMark.present.letterColor
        case .tooShort, .notAWord: return .onAccentFill
        }
    }
}

private struct HuntingView: View {
    let play: WordHuntPlay
    let grid: HuntGrid

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var trace = HuntTrace()

    var body: some View {
        Group {
            // A phone on its side has no room for the numbers above the letters.
            if verticalSizeClass == .compact {
                HStack(spacing: 20) {
                    HuntBoardView(play: play, grid: grid, trace: trace)
                    VStack(spacing: 8) { details }
                        .frame(width: 240)
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 10) {
                    GameCounters(secondsLeft: play.secondsLeft, score: play.score)
                    HuntWordLine(play: play, grid: grid, trace: trace)
                    HuntBoardView(play: play, grid: grid, trace: trace)
                        // The letters matter more than the list of words, which gets what is left.
                        .layoutPriority(1)
                    HuntFoundWords(words: play.words)
                        .frame(minHeight: 64)
                }
                .frame(maxWidth: 600)
                .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(trigger: play.attempt) { _, attempt in
            attempt.map { $0.verdict == .found ? .success : .impact(flexibility: .rigid, intensity: 0.5) }
        }
        .sensoryFeedback(.selection, trigger: trace.path) { _, path in !path.isEmpty }
        .onChange(of: play.secondsLeft) { _, seconds in
            // Every second would drown out everything else.
            if seconds == 30 || seconds == 10 {
                AccessibilityNotification.Announcement("\(seconds) seconds left").post()
            }
        }
    }

    @ViewBuilder
    private var details: some View {
        GameCounters(secondsLeft: play.secondsLeft, score: play.score)
        HuntWordLine(play: play, grid: grid, trace: trace)
        HuntFoundWords(words: play.words)
    }
}

/// The time and score above a game against the clock.
struct GameCounters: View {
    let secondsLeft: Int
    let score: Int

    var body: some View {
        HStack(alignment: .top) {
            figure(
                "Time", WordHuntText.time(secondsLeft), value: secondsLeft, alignment: .leading,
                color: secondsLeft <= 10 ? .red : .primary
            )
            Spacer(minLength: 8)
            figure("Score", GemBlitzText.number(score), value: score, alignment: .trailing)
        }
    }

    private func figure(
        _ title: String, _ text: String, value: Int, alignment: HorizontalAlignment, color: Color = .primary
    ) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Color.smallPrint)
            Text(text)
                .font(.system(.largeTitle, design: .rounded).bold())
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText(value: Double(value)))
                .animation(.snappy(duration: 0.25), value: value)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(text)
    }
}

/// The word under the finger, or what became of the last one.
private struct HuntWordLine: View {
    let play: WordHuntPlay
    let grid: HuntGrid
    let trace: HuntTrace

    var body: some View {
        let word = grid.spell(trace.path)
        let verdict = word.isEmpty ? play.attempt?.verdict : play.judge(word)
        // The last word only stays marked when it counted.
        let marked = word.isEmpty && verdict != .found ? nil : verdict
        Text(text(word, verdict))
            .font(.title3.weight(marked == nil ? .regular : .bold))
            .foregroundStyle(marked?.letterColor ?? .smallPrint)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(marked?.fill ?? .clear, in: Capsule())
            .frame(maxWidth: .infinity, minHeight: 44)
            // Entered words are announced.
            .accessibilityHidden(word.isEmpty)
            .accessibilityLabel(word)
    }

    private func text(_ word: String, _ verdict: HuntVerdict?) -> String {
        if word.isEmpty { return play.attempt.map(WordHuntText.attempt) ?? "Swipe to make a word" }
        return verdict == .found ? WordHuntText.worth(word) : word.uppercased()
    }
}

/// Newest first, so the last one is always in sight.
private struct HuntFoundWords: View {
    let words: [String]

    var body: some View {
        ScrollView {
            if !words.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(WordHuntText.words(words.count)) found")
                        .font(.subheadline)
                        .foregroundStyle(Color.smallPrint)
                    Text(words.reversed().map { $0.uppercased() }.joined(separator: "   "))
                        .accessibilityLabel(words.reversed().joined(separator: ", "))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// The 4 by 4 letters.
private struct HuntBoardView: View {
    let play: WordHuntPlay
    let grid: HuntGrid
    let trace: HuntTrace

    @GestureState private var isTouching = false

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let cell = side / CGFloat(WordHunt.gridSize)
            let path = trace.path
            let verdict = path.isEmpty ? nil : play.judge(grid.spell(path))
            ZStack {
                ForEach(grid.tiles.indices, id: \.self) { tile in
                    tileView(tile, verdict: path.contains(tile) ? verdict : nil, cell: cell)
                }
                Path { line in line.addLines(path.map { middle(of: $0, cell: cell) }) }
                    .stroke(
                        .white.opacity(0.45), style: StrokeStyle(lineWidth: cell * 0.12, lineCap: .round, lineJoin: .round)
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, isTouching, _ in isTouching = true }
                    .onChanged { trace.move(to: CGPoint(x: $0.location.x / cell, y: $0.location.y / cell)) }
                    .onEnded { value in
                        trace.move(to: CGPoint(x: value.location.x / cell, y: value.location.y / cell))
                        if let path = trace.release() { play.enter(path) }
                    }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .onChange(of: isTouching) { _, isTouching in
            guard !isTouching else { return }
            // A touch that ended by itself has been released by then.
            let touch = trace.touch
            Task { trace.cancel(touch: touch) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Letters")
    }

    private func middle(of tile: Int, cell: CGFloat) -> CGPoint {
        CGPoint(x: (CGFloat(HuntGrid.column(tile)) + 0.5) * cell, y: (CGFloat(HuntGrid.row(tile)) + 0.5) * cell)
    }

    /// - Parameter verdict: Of the word, while this tile is part of it.
    private func tileView(_ tile: Int, verdict: HuntVerdict?, cell: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cell * 0.16, style: .continuous)
        return Text(grid.tiles[tile].capitalized)
            // As large as the tile lets it be, whatever the text size.
            .font(.system(size: cell * 0.46, weight: .bold, design: .rounded))
            .foregroundStyle(verdict?.letterColor ?? .primary)
            .lineLimit(1)
            .frame(width: cell * 0.9, height: cell * 0.9)
            .background(verdict?.fill ?? .appSurface, in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(verdict == nil ? 0.12 : 0), lineWidth: 1) }
            .accessibilityElement()
            .accessibilityLabel(grid.tiles[tile].uppercased())
            .accessibilityValue("Row \(HuntGrid.row(tile) + 1), column \(HuntGrid.column(tile) + 1)")
            .accessibilityHint("Adds the letter. Again on the last one enters the word.")
            .accessibilityAddTraits(verdict == nil ? .isButton : [.isButton, .isSelected])
            .accessibilityAction { if let path = trace.tap(tile) { play.enter(path) } }
            .accessibilitySortPriority(Double(-tile))
            .position(middle(of: tile, cell: cell))
    }
}

// MARK: - Results

private struct WordHuntResultsView: View {
    let results: WordHuntContent.Results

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
                    Text(results.status)
                        .font(results.own == nil ? .title2.bold() : .body)
                }
                .fixedSize(horizontal: false, vertical: true)
                if !results.scores.isEmpty {
                    section("Scores") { PlayerScoreList(scores: results.scores) }
                }
                if !results.words.isEmpty {
                    section("Your Words") {
                        VStack(spacing: 6) {
                            ForEach(results.words, id: \.self, content: row)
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
                .modifier(GameResultPanel())
        }
    }

    private func row(_ word: String) -> some View {
        let points = WordHunt.points(for: word)
        return HStack {
            Text(word.uppercased())
            Spacer(minLength: 8)
            Text(GemBlitzText.number(points))
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(word), \(GemBlitzText.points(points))")
    }
}
