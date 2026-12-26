import SwiftUI

/// Sudoku Mini opened from the thread, as a sheet.
struct SudokuSheet: View {
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: SudokuPlay

    init(
        play: SudokuPlay, followed: FollowedGame?, uid: String, name: @escaping (String) -> String?,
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
            SudokuScreen(
                content: SudokuContent(session: play.session, followed: followed, uid: uid, name: name),
                onPlay: play.play,
                actions: SudokuActions(
                    select: play.select, enter: play.enter, toggleNotes: play.toggleNotes,
                    erase: play.erase, undo: play.undo, hint: play.hint
                ),
                onRetry: play.retry
            )
            .navigationTitle(SudokuMini.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The board is kept, so closing never needs a question.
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

/// What someone can do on the board.
struct SudokuActions {
    var select: (Int) -> Void = { _ in }
    var enter: (Int) -> Void = { _ in }
    var toggleNotes: () -> Void = {}
    var erase: () -> Void = {}
    var undo: () -> Void = {}
    var hint: () -> Void = {}
}

/// Every state of the game screen, from plain values.
struct SudokuScreen: View {
    let content: SudokuContent
    var onPlay: () -> Void = {}
    var actions = SudokuActions()
    var onRetry: () -> Void = {}

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                SudokuReadyView(ready: ready, onPlay: onPlay)
            case .playing(let board):
                SudokuPlayingView(board: board, actions: actions)
            case .sendFailed(let message):
                ContentUnavailableView {
                    Label("Your Board Wasn't Sent", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\(message) The time is still running.")
                        .foregroundStyle(Color.smallPrint)
                } actions: {
                    Button("Try Again", action: onRetry)
                        .buttonStyle(.accentProminent)
                }
            case .results(let results):
                SudokuResultsView(results: results)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.sudokuMini.symbol)
            }
        }
        .appScreenBackground()
    }
}

private struct SudokuReadyView: View {
    let ready: SudokuContent.Ready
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
                    Text("Fill the board so that every row, every column and every box has the digits 1 to \(SudokuMini.size) once. Everyone in this chat gets the same Sudoku, and the fastest wins.")
                    Text("Tap a cell, then a digit. Turn on Notes to pencil in what could go there. Each wrong digit and each hint adds \(SudokuMini.penaltySeconds) seconds to your time.")
                    Text("The time starts when you tap Play and doesn't stop, even if you close the game.")
                        .fontWeight(.semibold)
                    Text("The game stays open for a day. You see everyone's times once you have finished.")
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
}

// MARK: - The board

/// The 36 cells, as large as there is room. The digits that were there from the start are bold,
/// others have the app's color, and wrong ones are underlined in a red cell.
struct SudokuGrid: View {
    let game: SudokuGame
    var selected: Int?
    /// Nil for a board to look at only.
    var onSelect: ((Int) -> Void)?

    private static let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

    var body: some View {
        GeometryReader { geometry in
            let side = geometry.size.width / CGFloat(SudokuMini.size)
            VStack(spacing: 0) {
                ForEach(0..<SudokuMini.size, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<SudokuMini.size, id: \.self) { column in
                            cell(row * SudokuMini.size + column, side: side)
                        }
                    }
                }
            }
            .overlay { lines }
        }
        .aspectRatio(1, contentMode: .fit)
        .background(Color.appBackground)
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(Color.primary, lineWidth: 2) }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var lines: some View {
        Canvas { context, size in
            func draw(isBox: Bool) {
                var path = Path()
                for line in 1..<SudokuMini.size {
                    let at = size.width * CGFloat(line) / CGFloat(SudokuMini.size)
                    if (line % SudokuMini.boxColumns == 0) == isBox {
                        path.move(to: CGPoint(x: at, y: 0))
                        path.addLine(to: CGPoint(x: at, y: size.height))
                    }
                    if (line % SudokuMini.boxRows == 0) == isBox {
                        path.move(to: CGPoint(x: 0, y: at))
                        path.addLine(to: CGPoint(x: size.width, y: at))
                    }
                }
                context.stroke(path, with: .color(.primary.opacity(isBox ? 1 : 0.25)), lineWidth: isBox ? 2 : 1)
            }
            draw(isBox: false)
            draw(isBox: true)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func cell(_ cell: Int, side: CGFloat) -> some View {
        let isSelected = cell == selected
        let face = SudokuCell(game: game, cell: cell, isSelected: isSelected, side: side)
            .frame(width: side, height: side)
            .background(fill(cell))
            .contentShape(Rectangle())
        Group {
            if let onSelect {
                Button { onSelect(cell) } label: { face }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
            } else {
                face.accessibilityElement()
            }
        }
        .accessibilityLabel(SudokuText.place(cell))
        .accessibilityValue(SudokuText.content(game, cell))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func fill(_ cell: Int) -> Color {
        // Red on the orange of a selected cell is hard to read, so there the cell is red instead.
        if game.isWrong(cell) { return .red.opacity(cell == selected ? 0.5 : 0.15) }
        guard let selected else { return .clear }
        if cell == selected { return .accentFill.opacity(0.45) }
        // Where else the digit of the selected cell is.
        if game.digits[cell] != 0, game.digits[cell] == game.digits[selected] { return .accentFill.opacity(0.22) }
        return SudokuMini.peers[selected].contains(cell) ? .primary.opacity(0.07) : .clear
    }
}

/// As large as the cell allows, whatever text size the device is set to.
private struct SudokuCell: View {
    let game: SudokuGame
    let cell: Int
    let isSelected: Bool
    let side: CGFloat

    var body: some View {
        let digit = game.digits[cell]
        if digit != 0 {
            let isWrong = game.isWrong(cell)
            Text(verbatim: "\(digit)")
                .font(.system(size: side * 0.55, weight: game.isGiven(cell) ? .bold : .medium, design: .rounded))
                // Not only the color says so.
                .underline(isWrong)
                .foregroundStyle(isSelected || game.isGiven(cell) ? .primary : isWrong ? .red : Color.accentColor)
        } else {
            notes
        }
    }

    /// Each digit always in the same place.
    private var notes: some View {
        VStack(spacing: 0) {
            ForEach(0..<SudokuMini.boxRows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(1...SudokuMini.boxColumns, id: \.self) { column in
                        let digit = row * SudokuMini.boxColumns + column
                        Text(verbatim: game.notes[cell].contains(digit) ? "\(digit)" : " ")
                            .font(.system(size: side * 0.27, weight: .medium, design: .rounded))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
        }
        .foregroundStyle(Color.primary.opacity(0.75))
        .padding(side * 0.06)
    }
}

// MARK: - Playing

private struct SudokuPlayingView: View {
    let board: SudokuContent.Board
    let actions: SudokuActions

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // A phone on its side has no room for the buttons under the board.
        let isLow = verticalSizeClass == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 12))
        layout {
            if !isLow { counters }
            SudokuGrid(game: board.game, selected: board.selected, onSelect: actions.select)
                .frame(maxWidth: 520)
            VStack(spacing: 10) {
                if isLow { counters }
                message
                digits
                tools
            }
            .frame(maxWidth: isLow ? 320 : 520)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sensoryFeedback(.selection, trigger: board.selected)
        .sensoryFeedback(.error, trigger: board.game.mistakes) { old, new in new > old }
        .sensoryFeedback(.success, trigger: board.isSolved) { _, isSolved in isSolved }
        .onChange(of: board.game.penalty) {
            if let message = board.message { AccessibilityNotification.Announcement(message).post() }
        }
        .onChange(of: board.isSolved) { _, isSolved in
            if isSolved { AccessibilityNotification.Announcement("Solved!").post() }
        }
    }

    private var counters: some View {
        HStack {
            TimelineView(.periodic(from: board.startedAt, by: 1)) { context in
                counter("Time", board.seconds(at: context.date), symbol: "clock")
            }
            Spacer(minLength: 8)
            counter("Penalties", board.game.penalty, symbol: "plus")
                .foregroundStyle(board.game.penalty > 0 ? Color.red : .primary)
        }
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: 520)
    }

    private func counter(_ title: String, _ seconds: Int, symbol: String) -> some View {
        Label("\(title) \(LinksText.time(seconds))", systemImage: symbol)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityValue(LinksText.spokenTime(seconds))
    }

    /// Keeps its place when empty, so the board never moves.
    private var message: some View {
        let text = board.isSolved ? "Solved!" : board.message ?? (board.selected == nil ? "Tap a cell to start" : nil)
        return Text(text ?? " ")
            .font(.headline)
            .foregroundStyle(board.message == nil ? Color.primary : .red)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 24)
            .accessibilityHidden(text == nil)
    }

    private var digits: some View {
        HStack(spacing: 6) {
            ForEach(1...SudokuMini.size, id: \.self) { digit in
                Button { actions.enter(digit) } label: {
                    Text(verbatim: "\(digit)")
                        .font(.system(.title, design: .rounded).weight(board.isNoting ? .regular : .semibold))
                        .frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(SudokuKeyStyle())
                // Nothing is left to do with a digit that is in all its places.
                .disabled(!board.canEnter || board.game.isComplete(digit))
                .keyboardShortcut(KeyEquivalent(Character("\(digit)")), modifiers: [])
                .accessibilityLabel(board.isNoting ? "Note \(digit)" : "\(digit)")
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var tools: some View {
        HStack(spacing: 6) {
            tool("Notes", symbol: "pencil", isOn: board.isNoting, action: actions.toggleNotes)
                .disabled(board.isSolved)
                .keyboardShortcut("n", modifiers: [])
                .accessibilityValue(board.isNoting ? "On" : "Off")
            tool("Erase", symbol: "delete.left", action: actions.erase)
                .disabled(!board.canErase)
                .keyboardShortcut(.delete, modifiers: [])
            tool("Undo", symbol: "arrow.uturn.backward", action: actions.undo)
                .disabled(!board.canUndo)
                .keyboardShortcut("z")
            tool("Hint", symbol: "lightbulb", action: actions.hint)
                .disabled(!board.canEnter)
        }
    }

    private func tool(_ title: String, symbol: String, isOn: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .font(.system(size: 21))
                    .frame(height: 26)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(SudokuKeyStyle(isPlain: true, isOn: isOn))
        .accessibilityLabel(title)
    }
}

/// The digits, and the tools under them without a background while they are off.
private struct SudokuKeyStyle: ButtonStyle {
    var isPlain = false
    var isOn = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .foregroundStyle(isOn ? Color.onAccentFill : .primary)
            .background { shape.fill(isOn ? Color.accentFill : .primary.opacity(isPlain ? 0 : 0.12)) }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.35)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .hoverEffect(.highlight)
    }
}

// MARK: - Results

private struct SudokuResultsView: View {
    let results: SudokuContent.Results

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

                if !results.scores.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        title("Times")
                        Text("With \(SudokuMini.penaltySeconds) seconds for each mistake and hint")
                            .foregroundStyle(Color.smallPrint)
                        PlayerScoreList(scores: results.scores)
                            .modifier(GameResultPanel())
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    title("Solution")
                    SudokuGrid(game: results.solution)
                        .frame(maxWidth: 260)
                }
            }
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding()
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}
