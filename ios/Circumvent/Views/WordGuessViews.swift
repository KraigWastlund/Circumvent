import SwiftUI

/// Word Guess opened from the thread, as a sheet.
struct WordGuessSheet: View {
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: WordGuessPlay

    init(
        play: WordGuessPlay, followed: FollowedGame?, uid: String, name: @escaping (String) -> String?,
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
            WordGuessScreen(
                content: WordGuessContent(session: play.session, followed: followed, uid: uid, name: name),
                onPlay: play.play,
                onType: play.type,
                onDelete: play.deleteLetter,
                onSubmit: play.submit
            )
            .navigationTitle(WordGuess.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The guesses are kept, so closing never needs a question.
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
        .onChange(of: followed?.hasPlayed(uid) == true, initial: true) { _, hasPlayed in
            if hasPlayed { play.loadOwnResult() }
        }
    }
}

/// Every state of the game screen, from plain values.
struct WordGuessScreen: View {
    let content: WordGuessContent
    var onPlay: () -> Void = {}
    var onType: (Character) -> Void = { _ in }
    var onDelete: () -> Void = {}
    var onSubmit: () -> Void = {}

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                WordGuessReadyView(ready: ready, onPlay: onPlay)
            case .guessing(let guessing):
                WordGuessingView(guessing: guessing, onType: onType, onDelete: onDelete, onSubmit: onSubmit)
            case .results(let results):
                WordGuessResultsView(results: results)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.wordGuess.symbol)
            }
        }
        .appScreenBackground()
    }
}

private struct WordGuessReadyView: View {
    let ready: WordGuessContent.Ready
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
                    Text("Find the secret word of \(WordGuess.wordLength) letters in \(WordGuess.maxGuesses) guesses. Everyone in this chat gets the same word.")
                    legend(.correct, "The letter is in the correct spot")
                    legend(.present, "The letter is in the word, in another spot")
                    legend(.absent, "The letter isn't in the word")
                    Text("There's no timer, and you can leave and come back. The game stays open for a day. You see how everyone did once you have finished.")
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
                GameButton(title: ready.isJoining ? "Opening…" : "Play", action: onPlay)
                    .disabled(ready.isJoining)
            }
        }
    }

    private func legend(_ mark: WordMark, _ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            WordTile(letter: nil, mark: mark)
                .frame(width: 26, height: 26)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(mark.colorName): \(text)")
    }
}

// MARK: - Tiles

extension WordMark {
    var fill: Color {
        switch self {
        case .correct: return Color(red: 46 / 255, green: 125 / 255, blue: 50 / 255)
        case .present: return Color(red: 242 / 255, green: 194 / 255, blue: 48 / 255)
        case .absent: return Color(red: 104 / 255, green: 107 / 255, blue: 115 / 255)
        }
    }

    /// Readable on `fill`: white is too pale on the yellow.
    var letterColor: Color { self == .present ? .onAccentFill : .white }

    var colorName: String {
        switch self {
        case .correct: return "Green"
        case .present: return "Yellow"
        case .absent: return "Gray"
        }
    }

    /// Tells the colors apart for people who can't, when they asked iOS for that.
    var badge: String? {
        switch self {
        case .correct: return "checkmark"
        case .present: return "arrow.left.arrow.right"
        case .absent: return nil
        }
    }
}

/// One square, as large as the space it gets.
private struct WordTile: View {
    let letter: Character?
    let mark: WordMark?

    @Environment(\.accessibilityDifferentiateWithoutColor) private var needsBadge

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let shape = RoundedRectangle(cornerRadius: side * 0.14, style: .continuous)
            shape
                .fill(mark?.fill ?? .clear)
                .overlay {
                    if mark == nil {
                        shape.strokeBorder(Color.primary.opacity(letter == nil ? 0.25 : 0.6), lineWidth: 2)
                    }
                }
                .overlay {
                    if let letter {
                        Text(letter.uppercased())
                            .font(.system(size: side * 0.56, weight: .bold, design: .rounded))
                            .foregroundStyle(mark?.letterColor ?? .primary)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if needsBadge, let mark, let badge = mark.badge {
                        Image(systemName: badge)
                            .font(.system(size: side * 0.2, weight: .bold))
                            .foregroundStyle(mark.letterColor)
                            .padding(side * 0.07)
                    }
                }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A tile of the board, which turns over once its guess is judged.
private struct TurningTile: View {
    static let turnTime = 0.3

    let letter: Character?
    let mark: WordMark?
    let column: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What is on the side that shows. Changes halfway through the turn.
    @State private var shownMark: WordMark?
    @State private var angle = 0.0

    init(letter: Character?, mark: WordMark?, column: Int) {
        self.letter = letter
        self.mark = mark
        self.column = column
        // Guesses from before the game was opened don't turn over again.
        _shownMark = State(initialValue: mark)
    }

    var body: some View {
        WordTile(letter: letter, mark: shownMark)
            .rotation3DEffect(.degrees(angle), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
            .scaleEffect(letter == nil || reduceMotion ? 1 : 1.03)
            .animation(.snappy(duration: 0.12), value: letter)
            .onChange(of: mark) { _, mark in turn(to: mark) }
    }

    private func turn(to mark: WordMark?) {
        guard mark != nil, !reduceMotion else {
            withAnimation(.easeOut(duration: 0.2)) { shownMark = mark }
            return
        }
        withAnimation(.easeIn(duration: Self.turnTime / 2).delay(Double(column) * Self.turnTime)) {
            angle = 90
        } completion: {
            shownMark = mark
            angle = -90
            withAnimation(.easeOut(duration: Self.turnTime / 2)) { angle = 0 }
        }
    }
}

/// The six rows: judged guesses, then the one being typed, then empty ones.
private struct WordBoardView: View {
    let guessing: WordGuessContent.Guessing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var board: WordBoard { guessing.board }

    var body: some View {
        VStack(spacing: 6) {
            ForEach(0..<WordGuess.maxGuesses, id: \.self) { index in
                let isShaking = index == board.guesses.count && !reduceMotion
                row(index)
                    .keyframeAnimator(initialValue: 0.0, trigger: guessing.refusals) { row, x in
                        row.offset(x: x)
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
        .aspectRatio(CGFloat(WordGuess.wordLength) / CGFloat(WordGuess.maxGuesses), contentMode: .fit)
    }

    private func row(_ index: Int) -> some View {
        let isJudged = board.guesses.indices.contains(index) && board.marks.indices.contains(index)
        let letters = Array(isJudged ? board.guesses[index] : index == board.guesses.count ? guessing.typed : "")
        let marks = isJudged ? WordMark.row(board.marks[index]) : []
        return HStack(spacing: 6) {
            ForEach(0..<WordGuess.wordLength, id: \.self) { column in
                TurningTile(
                    letter: letters.indices.contains(column) ? letters[column] : nil,
                    mark: marks.indices.contains(column) ? marks[column] : nil,
                    column: column
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Guess \(index + 1)")
        .accessibilityValue(
            isJudged ? WordGuessText.spoken(board.guesses[index], board.marks[index])
                : letters.isEmpty ? "Empty" : letters.map { $0.uppercased() }.joined(separator: " ")
        )
    }
}

// MARK: - Guessing

private struct WordGuessingView: View {
    let guessing: WordGuessContent.Guessing
    let onType: (Character) -> Void
    let onDelete: () -> Void
    let onSubmit: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// So a keyboard connected to an iPad types here.
    @FocusState private var isFocused: Bool

    var body: some View {
        // A phone on its side has no room for the keys under the board.
        let isLow = verticalSizeClass == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 10))
        layout {
            WordBoardView(guessing: guessing)
                .frame(maxWidth: 440, maxHeight: .infinity)
            VStack(spacing: 10) {
                message
                WordKeyboard(
                    marks: guessing.board.keys, isSending: guessing.isSending,
                    onType: onType, onDelete: onDelete, onSubmit: onSubmit
                )
            }
            .frame(maxWidth: 620)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(phases: [.down, .repeat], action: pressed)
        .sensoryFeedback(.error, trigger: guessing.refusals)
        .sensoryFeedback(.success, trigger: WordMark.isSolved(guessing.board.marks)) { _, isSolved in isSolved }
        .onChange(of: guessing.board) { _, board in
            guard let guess = board.guesses.last, let marks = board.marks.last else { return }
            AccessibilityNotification.Announcement(WordGuessText.spoken(guess, marks)).post()
        }
        .onChange(of: guessing.refusals) {
            if let message = guessing.message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    /// Keeps its place when empty, so the board never moves.
    private var message: some View {
        Text(guessing.message ?? " ")
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 24)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityHidden(guessing.message == nil)
    }

    private func pressed(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.key {
        case .return:
            if press.phase == .down { onSubmit() }
        case .delete:
            onDelete()
        default:
            guard press.phase == .down, let letter = press.characters.lowercased().first,
                  ("a"..."z").contains(letter) else { return .ignored }
            onType(letter)
        }
        return .handled
    }
}

private struct WordKeyboard: View {
    private static let gap: CGFloat = 5
    private static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)

    let marks: [Character: WordMark]
    let isSending: Bool
    let onType: (Character) -> Void
    let onDelete: () -> Void
    let onSubmit: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var keyHeight: CGFloat {
        verticalSizeClass == .compact ? 44 : horizontalSizeClass == .regular ? 60 : 52
    }

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, (geometry.size.width - 9 * Self.gap) / 10)
            let wide = max(0, (geometry.size.width - 7 * width - 8 * Self.gap) / 2)
            VStack(spacing: Self.gap) {
                ForEach(Self.rows.indices, id: \.self) { index in
                    let isLast = index == Self.rows.count - 1
                    HStack(spacing: Self.gap) {
                        if isLast { delete.frame(width: wide) }
                        ForEach(Self.rows[index], id: \.self) { letter in
                            key(letter).frame(width: width)
                        }
                        if isLast { enter.frame(width: wide) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(height: 3 * keyHeight + 2 * Self.gap)
        // The colors follow once the tiles have turned over.
        .animation(.easeOut(duration: 0.25).delay(Double(WordGuess.wordLength) * TurningTile.turnTime), value: marks)
    }

    private func key(_ letter: Character) -> some View {
        let mark = marks[letter]
        return Button { onType(letter) } label: {
            Text(letter.uppercased())
                .font(.system(size: 20, weight: .semibold, design: .rounded))
        }
        .buttonStyle(WordKeyStyle(fill: mark?.fill, letterColor: mark?.letterColor, height: keyHeight))
        .accessibilityLabel(letter.uppercased())
        .accessibilityValue(mark?.spoken ?? "")
    }

    private var enter: some View {
        Button(action: onSubmit) {
            ZStack {
                Text("ENTER")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .opacity(isSending ? 0 : 1)
                if isSending { ProgressView().tint(Color.onAccentFill) }
            }
        }
        .buttonStyle(WordKeyStyle(fill: .accentFill, letterColor: .onAccentFill, height: keyHeight))
        .disabled(isSending)
        .accessibilityLabel(isSending ? "Checking your guess" : "Enter")
    }

    private var delete: some View {
        Button(action: onDelete) {
            Image(systemName: "delete.left")
                .font(.system(size: 20, weight: .semibold))
        }
        .buttonStyle(WordKeyStyle(fill: nil, letterColor: nil, height: keyHeight))
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel("Delete")
    }
}

private struct WordKeyStyle: ButtonStyle {
    let fill: Color?
    let letterColor: Color?
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        configuration.label
            .foregroundStyle(letterColor ?? .primary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background { shape.fill(fill ?? Color.primary.opacity(0.14)) }
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .hoverEffect(.highlight)
    }
}

// MARK: - Results

private struct WordGuessResultsView: View {
    let results: WordGuessContent.Results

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

                section("The Word") {
                    row(letters: results.word, marks: String(repeating: "c", count: WordGuess.wordLength), side: 48)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(results.word)
                }
                if let board = results.board {
                    section("Your Guesses") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(zip(board.guesses, board.marks).enumerated()), id: \.offset) { _, guess in
                                row(letters: guess.0, marks: guess.1, side: 34)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(guess.0)
                                    .accessibilityValue(WordGuessText.spoken(guess.0, guess.1))
                            }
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
                            VStack(alignment: .leading, spacing: 8) {
                                PlayerScoreList(scores: [player])
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(player.pattern.enumerated()), id: \.offset) { _, marks in
                                        row(letters: nil, marks: marks, side: 18)
                                    }
                                }
                                .accessibilityHidden(true)
                            }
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

    private func row(letters: String?, marks: String, side: CGFloat) -> some View {
        let letters = Array(letters ?? "")
        return HStack(spacing: side < 20 ? 3 : 4) {
            ForEach(Array(WordMark.row(marks).enumerated()), id: \.offset) { index, mark in
                WordTile(letter: letters.indices.contains(index) ? letters[index] : nil, mark: mark)
                    .frame(width: side, height: side)
            }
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
