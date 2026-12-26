import SwiftUI

/// What a game card in the thread shows and does.
struct GameCardInfo {
    var mode: GameMode
    var state: GameCardState
    var onOpen: () -> Void
}

/// A game inside a message: how it's going, and a button to play or see the results. Drawn in
/// the surrounding text color, so it fits every bubble color.
struct GameCardContent: View {
    let info: GameCardInfo
    var onLongPress: () -> Void = {}

    private var state: GameCardState { info.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Label(info.mode.title, systemImage: info.mode.symbol)
                    .font(.headline)
                Text(state.status)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "React", onLongPress)

            if !state.scores.isEmpty {
                PlayerScoreList(scores: state.scores)
                    .font(.subheadline)
            }

            if let action = state.action {
                Text(action)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background { Capsule().opacity(0.18) }
                    .contentShape(Capsule())
                    .onTapGesture(perform: info.onOpen)
                    // On the button too: its tap would otherwise win from the card's long press.
                    .onLongPressGesture(perform: onLongPress)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(action)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the game")
                    .accessibilityAction { info.onOpen() }
            }
        }
        .padding(12)
        .frame(maxWidth: 300, alignment: .leading)
        .contentShape(Rectangle())
        .onLongPressGesture(perform: onLongPress)
        .animation(.easeOut(duration: 0.2), value: state)
    }
}

/// Names and scores, highest first, with a trophy for the winners.
struct PlayerScoreList: View {
    let scores: [PlayerScore]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(scores) { player in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(player.name)
                            .fontWeight(player.isWinner ? .semibold : .regular)
                        if let detail = player.detail {
                            Text(detail)
                                .font(.footnote)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if player.isWinner {
                        Image(systemName: "trophy.fill")
                            .imageScale(.small)
                    }
                    if let tile = player.topTile {
                        SprintTileBadge(value: tile)
                    }
                    Text(player.text)
                        .fontWeight(player.isWinner ? .semibold : .regular)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(player.name), \(player.spoken)\(player.isWinner ? ", winner" : "")"
                )
                if !player.linksPattern.isEmpty {
                    LinksPatternStrip(pattern: player.linksPattern)
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

/// The game opened from the thread, as a sheet.
struct GameSheet: View {
    let level: TriviaLevel
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: GamePlay
    @State private var asksToLeave = false

    init(
        play: GamePlay, level: TriviaLevel, followed: FollowedGame?, uid: String,
        name: @escaping (String) -> String?,
        listenToCard: @escaping (@escaping (Message?) -> Void) -> () -> Void
    ) {
        _play = State(wrappedValue: play)
        self.level = level
        self.followed = followed
        self.uid = uid
        self.name = name
        self.listenToCard = listenToCard
    }

    var body: some View {
        NavigationStack {
            GameScreen(
                content: GameScreenContent(session: play.session, followed: followed, uid: uid, name: name),
                onPlay: play.play,
                onChoose: play.choose,
                onNext: play.next,
                onRetry: play.retrySending
            )
            .navigationTitle(level.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if play.session.hasUnsentAnswers { asksToLeave = true } else { dismiss() }
                    }
                    .confirmationDialog("Leave this game?", isPresented: $asksToLeave, titleVisibility: .visible) {
                        Button("Leave", role: .destructive) { dismiss() }
                        Button("Keep Playing", role: .cancel) {}
                    } message: {
                        Text("Your answers won't be saved. You can play again from the first question.")
                    }
                }
            }
        }
        .interactiveDismissDisabled(play.session.blocksSwipe)
        // Here and not in the thread, whose own messages are hidden under this.
        .alert("This game was deleted", isPresented: .constant(play.session.isDeleted && !asksToLeave)) {
            Button("OK") { dismiss() }
        }
        .onAppear { play.followCard(listenToCard) }
        .onDisappear { play.stopFollowingCard() }
        .onChange(of: play.session.isDeleted) { _, isDeleted in
            if isDeleted { asksToLeave = false }
        }
        .onChange(of: followed?.hasPlayed(uid) == true, initial: true) { _, hasPlayed in
            if hasPlayed { play.loadOwnResult() }
        }
    }
}

/// Every state of the game screen, from plain values.
struct GameScreen: View {
    let content: GameScreenContent
    var onPlay: () -> Void = {}
    var onChoose: (Int) -> Void = { _ in }
    var onNext: () -> Void = {}
    var onRetry: () -> Void = {}

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                GameReadyView(ready: ready, onPlay: onPlay)
            case .question(let question):
                GameQuestionView(question: question, onChoose: onChoose, onNext: onNext)
                    // Each question starts at the top.
                    .id(question.number)
            case .sending:
                ProgressView("Sending your answers…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .sendFailed(let message):
                ContentUnavailableView {
                    Label("Your Answers Weren't Sent", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(message)
                        .foregroundStyle(Color.smallPrint)
                } actions: {
                    Button("Try Again", action: onRetry)
                        .buttonStyle(.accentProminent)
                }
            case .results(let results):
                GameResultsView(results: results)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.trivia(.mixed).symbol)
            }
        }
        .appScreenBackground()
    }
}

/// Scrolls when the text is large, with the button always in reach.
struct GamePage<Content: View, Footer: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding()
        }
        // With large text the bar can end right between two choices, as if there were no more.
        .scrollIndicatorsFlash(onAppear: true)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footer
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
                .padding()
                .background { Color.appBackground.ignoresSafeArea(edges: .bottom) }
                .overlay(alignment: .top) { Divider() }
        }
    }
}

struct GameButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.accentProminent)
        .controlSize(.large)
    }
}

private struct GameReadyView: View {
    let ready: GameScreenContent.Ready
    let onPlay: () -> Void

    var body: some View {
        GamePage {
            VStack(alignment: .leading, spacing: 12) {
                Text(ready.played)
                    .font(.title2.bold())
                if ready.canPlay {
                    Text("Up to \(TriviaGame.maxPlayers) people answer the same \(TriviaGame.questionCount) questions. Take your time: there's no timer, and the game stays open for a day.")
                    Text("You see everyone's scores once you have played.")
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
                GameButton(title: ready.isJoining ? "Getting Questions…" : "Play", action: onPlay)
                    .disabled(ready.isJoining)
            }
        }
    }
}

private struct GameQuestionView: View {
    let question: GameScreenContent.Question
    let onChoose: (Int) -> Void
    let onNext: () -> Void

    @AccessibilityFocusState private var isQuestionFocused: Bool

    private var isLast: Bool { question.number == question.total }

    var body: some View {
        GamePage {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Question \(question.number) of \(question.total)")
                        .font(.subheadline)
                        .foregroundStyle(Color.smallPrint)
                    ProgressView(value: Double(question.number), total: Double(question.total))
                        .accessibilityHidden(true)
                }
                Text(question.question.text)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isQuestionFocused)
                VStack(spacing: 10) {
                    ForEach(Array(question.question.choices.enumerated()), id: \.offset) { index, choice in
                        GameChoiceButton(text: choice, isChosen: question.choice == index) { onChoose(index) }
                    }
                }
            }
        } footer: {
            GameButton(title: isLast ? "Send Answers" : "Next", action: onNext)
                .disabled(question.choice == nil)
        }
        .onAppear { if question.number > 1 { isQuestionFocused = true } }
    }
}

private struct GameChoiceButton: View {
    let text: String
    let isChosen: Bool
    let action: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChosen ? Color.accentColor : .smallPrint)
                    .accessibilityHidden(true)
                Text(text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(minHeight: 52)
            .background(Color.appSurface, in: shape)
            .overlay { shape.strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private struct GameResultsView: View {
    let results: GameScreenContent.Results

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    if let notice = results.notice {
                        Label(notice, systemImage: "clock")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let own = results.own {
                        Text(own)
                            .font(.title2.bold())
                    }
                    Text(results.status)
                        .font(results.own == nil ? .title2.bold() : .body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !results.scores.isEmpty {
                    section("Scores") {
                        PlayerScoreList(scores: results.scores)
                            .modifier(GameResultPanel())
                    }
                }
                section("Answers") {
                    ForEach(Array(results.questions.enumerated()), id: \.offset) { index, row in
                        answer(row, number: index + 1)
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

    private func answer(_ row: GameScreenContent.Results.Row, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(number). \(row.question)")
            Label {
                Text(row.rightChoice)
                    .fontWeight(.semibold)
                    .accessibilityLabel("\(row.isRight == true ? "You were right" : "Right answer"): \(row.rightChoice)")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            if let ownChoice = row.ownChoice {
                Label {
                    Text("You chose \(ownChoice)")
                } icon: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .modifier(GameResultPanel())
        .accessibilityElement(children: .combine)
    }
}

struct GameResultPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
