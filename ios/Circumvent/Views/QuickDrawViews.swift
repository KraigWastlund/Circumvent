import SwiftUI
import UIKit

/// Quick Draw opened from the thread. Opening it is joining; closing it is leaving until the next time.
struct QuickDrawCover: View {
    let followed: FollowedGame?
    let name: (String) -> String?
    let avatar: (String) -> MessageSenderAvatar
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var play: QuickDrawPlay
    @State private var voice: GameVoiceChat
    @State private var sounds = GameSounds()

    init(
        play: QuickDrawPlay, voice: GameVoiceChat, followed: FollowedGame?, name: @escaping (String) -> String?,
        avatar: @escaping (String) -> MessageSenderAvatar,
        listenToCard: @escaping (@escaping (Message?) -> Void) -> () -> Void
    ) {
        _play = State(wrappedValue: play)
        _voice = State(wrappedValue: voice)
        self.followed = followed
        self.name = name
        self.avatar = avatar
        self.listenToCard = listenToCard
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !isLow {
                    GameVoiceBar(voice: voice, isInvited: isWaiting, name: name, avatar: avatar)
                }
                QuickDrawScreen(
                    content: QuickDrawContent(session: play.session, followed: followed, uid: play.uid, name: name),
                    avatar: avatar,
                    pen: { play.pen },
                    actions: QuickDrawActions(
                        onPenDown: play.penDown, onPenMove: play.penMove, onPenUp: play.penUp, onColor: play.choose,
                        onEraser: play.toggleEraser, onUndo: play.undo, onClear: play.clear, onType: play.type,
                        onGuess: play.guess, onStart: play.start
                    )
                )
            }
            .appScreenBackground()
            .navigationTitle((isLow ? voice.status : nil) ?? QuickDraw.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if voice.isAvailable { GameVoiceButton(voice: voice) }
                    GameSoundButton(sounds: sounds)
                }
            }
        }
        .alert("This game was deleted", isPresented: .constant(play.session.isDeleted)) {
            Button("OK") { dismiss() }
        }
        .onAppear {
            play.followCard(listenToCard)
            play.setHere(true)
            voice.setHere(true)
        }
        .onDisappear {
            play.stopFollowingCard()
            voice.setHere(false)
            play.setHere(false)
        }
        .modifier(GameVoicePermissionAlert(voice: voice))
        // Also longer than the lobby does by itself: people are talking.
        .modifier(StaysAwake(isOn: isWaiting && voice.phase == .on))
        .onChange(of: followed?.game, initial: true) { _, game in
            play.changed(game)
            voice.changed(game, isPlaying: play.session.isJoined)
        }
        .onChange(of: play.session.isJoined) { _, isJoined in voice.changed(followed?.game, isPlaying: isJoined) }
        .onChange(of: play.session.isDeleted || play.session.refusal != nil) { _, isGone in if isGone { voice.close() } }
        .modifier(QuickDrawSounds(sounds: sounds, game: followed?.game, secondsLeft: play.session.secondsLeft))
        // Not while it's only inactive, such as under Control Center.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: leaveInBackground()
            case .active:
                play.setHere(true)
                voice.setHere(true)
            default: break
            }
        }
    }

    /// A phone on its side has no room for a bar, so its title says how the voice chat stands.
    private var isLow: Bool { verticalSizeClass == .compact }
    private var isWaiting: Bool { followed?.game?.isFinished == false && followed?.game?.live?.phase == .waiting }

    /// iOS stops the app soon, and the others would wait for someone who isn't there to draw.
    private func leaveInBackground() {
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            app.endBackgroundTask(id)
            id = .invalid
        }
        id = app.beginBackgroundTask(withName: "Leave Doodle Guess") { end() }
        // Also out of the voice chat: nobody should be heard who can't see that they are.
        var left = 2
        func leftOne() {
            left -= 1
            if left == 0 { end() }
        }
        voice.setHere(false) { leftOne() }
        play.setHere(false) { leftOne() }
    }
}

/// What someone can do in the lobby and in a round.
struct QuickDrawActions {
    /// Where on the canvas, from 0 to `QuickDraw.canvasSize`.
    var onPenDown: (Int, Int) -> Void = { _, _ in }
    var onPenMove: (Int, Int) -> Void = { _, _ in }
    var onPenUp: () -> Void = {}
    var onColor: (DrawColor) -> Void = { _ in }
    var onEraser: () -> Void = {}
    var onUndo: () -> Void = {}
    var onClear: () -> Void = {}
    var onType: (String) -> Void = { _ in }
    var onGuess: () -> Void = {}
    /// The host begins the game.
    var onStart: () -> Void = {}
}

/// Every state of the game's screen, from plain values.
struct QuickDrawScreen: View {
    let content: QuickDrawContent
    var avatar: (String) -> MessageSenderAvatar = {
        MessageSenderAvatar(name: $0, colorHex: AvatarPalette.colors[0], photoURL: nil)
    }
    /// The line under the finger.
    var pen: () -> StrokePart? = { nil }
    var actions = QuickDrawActions()

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView("Joining…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.quickDraw.symbol)
            case .waiting(let waiting):
                DrawWaitingView(waiting: waiting, avatar: avatar, onStart: actions.onStart)
            case .round(let round):
                DrawRoundView(round: round, pen: pen, actions: actions)
            case .ended(let status, let scores):
                GameResultsPage {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(status)
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        DrawScores(scores: scores)
                    }
                }
            }
        }
        .appScreenBackground()
    }
}

private struct DrawScores: View {
    let scores: [PlayerScore]

    var body: some View {
        if !scores.isEmpty {
            PlayerScoreList(scores: scores)
                .modifier(GameResultPanel())
        }
    }
}

private struct DrawWaitingView: View {
    let waiting: QuickDrawContent.Waiting
    let avatar: (String) -> MessageSenderAvatar
    let onStart: () -> Void

    var body: some View {
        if let hint = waiting.hint {
            GamePage {
                VStack(alignment: .leading, spacing: 12) {
                    people
                    rules
                }
            } footer: {
                LobbyFooter(
                    problem: waiting.problem, hint: hint, action: waiting.isHost ? GameLobby.play : nil,
                    canStart: waiting.canStart, isStarting: waiting.isStarting, onStart: onStart
                )
            }
            .modifier(LobbyStaysAwake(people: waiting.people))
        } else {
            forSomeone
                // Someone who waits doesn't touch the screen, and would lose their place when it locks.
                .modifier(StaysAwake())
        }
    }

    /// Nobody is the host, or the game waits after its first round. It goes on by itself.
    private var forSomeone: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ProgressView()
                        .accessibilityHidden(true)
                    Text(waiting.round == nil ? "Waiting for someone to join" : "Waiting for someone to come back")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                }
                if let round = waiting.round {
                    Text("\(round) is over. The game goes on as soon as two people are here.")
                } else {
                    Text("The game starts as soon as someone else in the chat opens it.")
                }
                if !waiting.people.isEmpty { people }
                rules
                if let problem = waiting.problem {
                    Text(problem)
                        .foregroundStyle(.red)
                }
                DrawScores(scores: waiting.scores)
                    .padding(.top, 8)
            }
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding()
        }
    }

    private var people: some View {
        LobbyPeople(title: "Ready to play", people: waiting.people, avatar: avatar)
            .padding(.bottom, 8)
    }

    @ViewBuilder
    private var rules: some View {
        Text("One person gets a secret word and \(QuickDraw.drawSeconds) seconds to draw it. Everyone else watches and types guesses. The first right guess wins the round.")
        Text("The faster the guess, the more points, for the one who draws too. Winning rounds in a row brings extra. Then it's the next person's turn to draw.")
    }
}

// MARK: - A round

private struct DrawRoundView: View {
    let round: QuickDrawContent.Round
    let pen: () -> StrokePart?
    let actions: QuickDrawActions

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        GeometryReader { geometry in
            // A phone on its side has the rest beside the canvas. By the screen and not by the room
            // left: another layout when the keyboard opens would close it again.
            let isLow = verticalSizeClass == .compact
            // With the keyboard up, the drawing matters more than what others guessed.
            let isTight = !isLow && round.role == .guesser && geometry.size.height < 480
            let layout = isLow
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                : AnyLayout(VStackLayout(spacing: 8))
            layout {
                if !isLow {
                    heading(isTight: isTight)
                    // Above the canvas, where no hand is in the way.
                    if let pills = round.pills { GuessPills(pills: pills) }
                }
                DrawingCanvas(round: round, pen: pen, actions: actions)
                    .aspectRatio(1, contentMode: .fit)
                VStack(alignment: .leading, spacing: 8) {
                    if isLow {
                        heading(isTight: true)
                        if let pills = round.pills { GuessPills(pills: pills) }
                    }
                    below(isLow: isLow, isTight: isTight, height: geometry.size.height)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: isLow ? 900 : 640, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(trigger: round.role) { _, role in
            switch role {
            case .drawer: return .impact(weight: .heavy)
            case .reveal: return round.didWell ? .success : .impact(weight: .light)
            case .guesser: return nil
            }
        }
        .sensoryFeedback(.error, trigger: round.misses)
        .onChange(of: round.title, initial: true) {
            let detail = round.spokenDetail ?? round.detail
            announce([round.title, detail].compactMap { $0 }.joined(separator: ". "))
        }
        .onChange(of: round.misses) { if let message = round.message { announce(message) } }
        // Not what is being typed: every letter read aloud would drown out everything else.
        .onChange(of: round.pills?.first { $0.state == .wrong }?.spoken) { _, guess in if let guess { announce(guess) } }
        .onChange(of: round.problem) { _, problem in if let problem { announce(problem) } }
        .modifier(StaysAwake())
    }

    private func announce(_ text: String) { AccessibilityNotification.Announcement(text).post() }

    private func heading(isTight: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if !isTight {
                    Text(round.round)
                        .font(.subheadline)
                        .foregroundStyle(Color.smallPrint)
                }
                // What became of the last guess has no other place then.
                Text((isTight ? round.message : nil) ?? round.title)
                    .font(isTight ? .headline : .title2.bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                if let detail = round.detail {
                    Text(detail)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .accessibilityLabel(round.spokenDetail ?? detail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if round.role != .reveal {
                Text("\(round.secondsLeft)")
                    .font(.title.bold())
                    .monospacedDigit()
                    .foregroundStyle(round.secondsLeft <= 10 ? .red : .primary)
                    .accessibilityLabel("\(round.secondsLeft) seconds left")
            }
        }
    }

    @ViewBuilder
    private func below(isLow: Bool, isTight: Bool, height: CGFloat) -> some View {
        if let problem = round.problem {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(.red)
                .lineLimit(2)
        }
        switch round.role {
        case .drawer:
            DrawColors(selected: round.color, onColor: actions.onColor)
            // Large text on a narrow phone leaves room for the symbols only. Never a second row: that
            // would make the canvas smaller.
            ViewThatFits(in: .horizontal) {
                DrawTools(round: round, actions: actions)
                DrawTools(round: round, actions: actions).labelStyle(.iconOnly)
            }
        case .guesser:
            // On a phone on its side the text field is above the keyboard, whatever else has room.
            if !isLow { DrawGuesses(guesses: round.guesses, room: isTight ? 1 : QuickDrawContent.shownGuesses) }
            DrawGuessField(round: round, actions: actions)
            if !isLow, !isTight {
                // Always there, so nothing moves when it fills.
                Text(round.message ?? " ")
                    .font(.footnote)
                    .lineLimit(1)
                    .accessibilityHidden(round.message == nil)
            }
            if isLow { DrawGuesses(guesses: round.guesses, room: 1) }
        case .reveal:
            ScrollView { DrawScores(scores: round.scores) }
                .frame(maxHeight: isLow ? .infinity : height * 0.35)
        }
    }
}

/// What the others guess and type, for the person who draws. As high when it is empty: the canvas
/// must not change its size under the finger.
private struct GuessPills: View {
    let pills: [GuessPill]

    var body: some View {
        GuessPillView(pill: GuessPill(id: "", name: " ", text: " ", state: .wrong))
            .frame(maxWidth: .infinity)
            .hidden()
            .overlay {
                ScrollViewReader { reader in
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(pills) { GuessPillView(pill: $0).transition(.opacity) }
                        }
                        .animation(.easeOut(duration: 0.2), value: pills)
                    }
                    .scrollIndicators(.hidden)
                    // The newest are in front.
                    .onChange(of: pills.first?.id) { _, first in
                        if let first { reader.scrollTo(first, anchor: .leading) }
                    }
                }
            }
    }
}

private struct GuessPillView: View {
    let pill: GuessPill

    private static let mostWidth: CGFloat = 280
    private static let amber = Color(red: 1, green: 0.7, blue: 0)
    private static let green = Color(red: 0.18, green: 0.49, blue: 0.2)

    private var isTyping: Bool { pill.state == .typing }

    private var symbol: String {
        switch pill.state {
        case .typing: return "ellipsis"
        case .wrong: return "xmark"
        case .right: return "checkmark"
        }
    }

    private var fill: Color {
        switch pill.state {
        case .typing: return .appSurface.opacity(0.7)
        case .wrong: return Self.amber
        case .right: return Self.green
        }
    }

    private var ink: Color {
        switch pill.state {
        case .typing: return .smallPrint
        case .wrong: return .black
        case .right: return .white
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.headline)
                .symbolEffect(.variableColor.iterative, isActive: isTyping)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: pill.name)
                    .font(.caption.weight(.semibold))
                Text(verbatim: pill.text)
                    .font(.title2.weight(isTyping ? .regular : .bold))
                    .italic(isTyping)
                    // While typing, the end is what changes.
                    .truncationMode(isTyping ? .head : .tail)
            }
            .lineLimit(1)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: Self.mostWidth)
        .background(fill, in: shape)
        .overlay { shape.strokeBorder(isTyping ? Color.smallPrint : .clear, lineWidth: 1.5) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pill.spoken)
    }
}

/// The latest ones, with room for all of them from the start, so the canvas keeps its size.
private struct DrawGuesses: View {
    let guesses: [String]
    let room: Int

    var body: some View {
        Text(verbatim: Array(repeating: " ", count: room).joined(separator: "\n"))
            .frame(maxWidth: .infinity)
            .hidden()
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(guesses.suffix(room).enumerated()), id: \.offset) { _, guess in
                        Text(verbatim: guess)
                            .lineLimit(1)
                    }
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.smallPrint)
    }
}

private struct DrawGuessField: View {
    let round: QuickDrawContent.Round
    let actions: QuickDrawActions

    private var canSend: Bool { !round.typed.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            GameTextField(
                text: round.typed, placeholder: "What is it?", capitalization: .none,
                onType: actions.onType, onSend: actions.onGuess
            )
            Button(action: actions.onGuess) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .frame(width: 44, height: 44)
            }
            .disabled(!canSend)
            .accessibilityLabel("Guess")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 48)
        .background(Color.appSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct DrawTools: View {
    let round: QuickDrawContent.Round
    let actions: QuickDrawActions

    private var isErasing: Bool { round.color == nil }

    var body: some View {
        HStack(spacing: 20) {
            Button(action: actions.onEraser) {
                Label("Eraser", systemImage: isErasing ? "eraser.fill" : "eraser")
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    // Marked like the chosen color.
                    .background(isErasing ? Color.accentColor.opacity(0.15) : .clear, in: Capsule())
                    .overlay { Capsule().strokeBorder(isErasing ? Color.accentColor : .clear, lineWidth: 3) }
                    .contentShape(Capsule())
            }
            .accessibilityAddTraits(isErasing ? .isSelected : [])
            Group {
                Button(action: actions.onUndo) {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                        .lineLimit(1)
                        .frame(minWidth: 44, minHeight: 44)
                }
                Button(action: actions.onClear) {
                    Label("Clear", systemImage: "trash")
                        .lineLimit(1)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
            .disabled(!round.canErase)
        }
    }
}

private struct DrawColors: View {
    /// Nil while erasing.
    let selected: DrawColor?
    let onColor: (DrawColor) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(DrawColor.pens, id: \.self) { color in
                let isSelected = color == selected
                Button { onColor(color) } label: {
                    Circle()
                        .fill(color.color)
                        // Black on a dark screen.
                        .overlay { Circle().strokeBorder(.primary.opacity(0.25), lineWidth: 1) }
                        .frame(width: 28, height: 28)
                        .padding(5)
                        .overlay { Circle().strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 3) }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

// MARK: - The canvas

private extension DrawColor {
    var color: Color {
        Color(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255
        )
    }
}

private struct DrawingCanvas: View {
    let round: QuickDrawContent.Round
    let pen: () -> StrokePart?
    let actions: QuickDrawActions

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            Color.white
            StrokeLayer(parts: round.parts)
            PenLayer(pen: pen)
            if round.role == .drawer {
                // Another view each round, so a finger that is still down doesn't go on drawing.
                PenSurface(actions: actions).id(round.number)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.15), lineWidth: 1).allowsHitTesting(false) }
        .accessibilityElement(children: round.role == .drawer ? .contain : .ignore)
        .accessibilityLabel(round.role == .drawer ? "Canvas" : "The drawing")
    }
}

/// The only view that changes while the finger moves.
private struct PenLayer: View {
    let pen: () -> StrokePart?

    var body: some View { StrokeLayer(parts: pen().map { [$0] } ?? []) }
}

private struct StrokeLayer: View, Equatable {
    let parts: [StrokePart]

    var body: some View {
        Canvas { context, size in
            let scale = size.width / CGFloat(QuickDraw.canvasSize)
            for part in parts {
                let width = size.width * part.color.lineWidth
                let points = stride(from: 0, to: part.points.count - 1, by: 2).map {
                    CGPoint(x: CGFloat(part.points[$0]) * scale, y: CGFloat(part.points[$0 + 1]) * scale)
                }
                let color = GraphicsContext.Shading.color(part.color.color)
                if points.count == 1 {
                    let dot = CGRect(x: points[0].x - width / 2, y: points[0].y - width / 2, width: width, height: width)
                    context.fill(Path(ellipseIn: dot), with: color)
                } else {
                    var line = Path()
                    line.addLines(points)
                    context.stroke(line, with: color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// Follows the first finger; others do nothing. UIKit's touches also say when the system takes the
/// finger away, and everything between two frames, so fast curves stay round.
struct PenSurface: UIViewRepresentable {
    let actions: QuickDrawActions

    final class Surface: UIView {
        var actions = QuickDrawActions()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isMultipleTouchEnabled = false
            isAccessibilityElement = true
            // With VoiceOver the finger draws here as well.
            accessibilityTraits = .allowsDirectInteraction
            accessibilityLabel = "Canvas. Draw with one finger."
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        /// From 0 to `QuickDraw.canvasSize`, also for a finger that has left the canvas.
        static func place(_ point: CGPoint, in size: CGSize) -> (x: Int, y: Int) {
            func along(_ at: CGFloat, _ side: CGFloat) -> Int {
                let whole = CGFloat(QuickDraw.canvasSize)
                return side > 0 ? Int(min(max(at / side * whole, 0), whole)) : 0
            }
            return (along(point.x, size.width), along(point.y, size.height))
        }

        private func report(_ touch: UITouch, to action: (Int, Int) -> Void) {
            let (x, y) = Self.place(touch.preciseLocation(in: self), in: bounds.size)
            action(x, y)
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let touch = touches.first { report(touch, to: actions.onPenDown) }
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            for step in event?.coalescedTouches(for: touch) ?? [touch] { report(step, to: actions.onPenMove) }
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
            if let touch = touches.first { report(touch, to: actions.onPenMove) }
            actions.onPenUp()
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { actions.onPenUp() }
    }

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ surface: Surface, context: Context) { surface.actions = actions }
}
