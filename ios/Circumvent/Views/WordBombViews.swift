import SwiftUI
import UIKit

/// Word Bomb opened from the thread. Having it open is what puts someone in the circle.
struct WordBombCover: View {
    let followed: FollowedGame?
    let name: (String) -> String?
    let avatar: (String) -> MessageSenderAvatar
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var play: WordBombPlay
    @State private var sounds = GameSounds()

    init(
        play: WordBombPlay, followed: FollowedGame?, name: @escaping (String) -> String?,
        avatar: @escaping (String) -> MessageSenderAvatar,
        listenToCard: @escaping (@escaping (Message?) -> Void) -> () -> Void
    ) {
        _play = State(wrappedValue: play)
        self.followed = followed
        self.name = name
        self.avatar = avatar
        self.listenToCard = listenToCard
    }

    var body: some View {
        NavigationStack {
            WordBombScreen(
                content: WordBombContent(session: play.session, followed: followed, uid: play.uid, name: name),
                avatar: avatar,
                now: { play.now },
                onStart: play.start,
                onType: play.type,
                onSend: play.send
            )
            .navigationTitle(WordBomb.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) { GameSoundButton(sounds: sounds) }
            }
        }
        .alert("This game was deleted", isPresented: .constant(play.session.isDeleted)) {
            Button("OK") { dismiss() }
        }
        .onAppear {
            play.followCard(listenToCard)
            play.setHere(true)
        }
        .onDisappear {
            play.stopFollowingCard()
            play.setHere(false)
        }
        .onChange(of: followed?.game, initial: true) { _, game in play.changed(game) }
        .modifier(WordBombSounds(
            sounds: sounds, game: followed?.game, refusals: play.session.refusals, now: { play.now }
        ))
        // Not while it's only inactive, such as under Control Center.
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: leaveInBackground()
            case .active: play.setHere(true)
            default: break
            }
        }
    }

    /// iOS stops the app soon, and the others would wait for a whole fuse.
    private func leaveInBackground() {
        play.setHere(false)
        guard let leaving = play.presence else { return }
        let app = UIApplication.shared
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            app.endBackgroundTask(id)
            id = .invalid
        }
        id = app.beginBackgroundTask(withName: "Leave Word Bomb") { end() }
        Task {
            await leaving.value
            end()
        }
    }
}

/// Every state of the game's screen, from plain values.
struct WordBombScreen: View {
    let content: WordBombContent
    var avatar: (String) -> MessageSenderAvatar = {
        MessageSenderAvatar(name: $0, colorHex: AvatarPalette.colors[0], photoURL: nil)
    }
    var now: () -> Int = { 0 }
    var onStart: () -> Void = {}
    var onType: (String) -> Void = { _ in }
    var onSend: () -> Void = {}

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.wordBomb.symbol)
            case .waiting(let waiting):
                BombWaitingView(waiting: waiting, avatar: avatar, onStart: onStart)
            case .round(let round):
                BombRoundView(round: round, avatar: avatar, now: now, onType: onType, onSend: onSend)
            case .ended(let status, let scores):
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        Text(status)
                            .font(.title2.bold())
                            .accessibilityAddTraits(.isHeader)
                        BombScores(scores: scores)
                    }
                    .frame(maxWidth: 600, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding()
                }
            }
        }
        // Over both a round and what comes after it, because the last bang ends the round.
        .overlay { Bang(moment: content.moment) }
        .appScreenBackground()
    }
}

// MARK: - Between rounds

private struct BombWaitingView: View {
    let waiting: WordBombContent.Waiting
    let avatar: (String) -> MessageSenderAvatar
    let onStart: () -> Void

    var body: some View {
        GamePage {
            VStack(alignment: .leading, spacing: 12) {
                if let headline = waiting.headline {
                    Text(headline)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                }
                if waiting.isFirst {
                    Text("A bomb goes around with a few letters on it. When you have it, type a word with those letters in it before the fuse burns down.")
                    Text("Every word can be used once a round, the fuse gets shorter, and the letters get harder. You have \(WordBomb.lives) lives. The last one left wins the round.")
                    Text("Up to \(TriviaGame.maxPlayers) people can play. Whoever comes later watches and is in the next round.")
                }
                Text("In the next round")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 8)
                if waiting.players.isEmpty {
                    Text("Nobody yet")
                        .foregroundStyle(Color.smallPrint)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(waiting.players) { player in
                        VStack(spacing: 4) {
                            BombAvatar(avatar: avatar(player.id), size: 52)
                            Text(player.name)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(player.name)
                    }
                }
                BombScores(scores: waiting.scores)
                    .padding(.top, 8)
            }
        } footer: {
            VStack(spacing: 8) {
                if let line = waiting.problem ?? waiting.hint {
                    Text(line)
                        .foregroundStyle(waiting.problem == nil ? Color.smallPrint : .red)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                GameButton(title: waiting.isStarting ? "Starting…" : waiting.action, action: onStart)
                    .disabled(!waiting.canStart)
            }
        }
        .onChange(of: waiting.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
        .onAppear {
            if let headline = waiting.headline { AccessibilityNotification.Announcement(headline).post() }
        }
    }
}

private struct BombScores: View {
    let scores: [PlayerScore]

    var body: some View {
        if !scores.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Rounds won")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                PlayerScoreList(scores: scores)
                    .modifier(GameResultPanel())
            }
        }
    }
}

private struct BombAvatar: View {
    let avatar: MessageSenderAvatar
    let size: CGFloat

    var body: some View {
        AvatarView(name: avatar.name, colorHex: avatar.colorHex, photoURL: avatar.photoURL, size: size)
    }
}

// MARK: - A round

private struct BombRoundView: View {
    let round: WordBombContent.Round
    let avatar: (String) -> MessageSenderAvatar
    let now: () -> Int
    let onType: (String) -> Void
    let onSend: () -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// Changes each time this person gets the bomb.
    private var ownTurn: Int? { round.role == .hasBomb ? round.moment.turn : nil }

    var body: some View {
        // A phone on its side has no room for the text field under the circle.
        let isLow = verticalSizeClass == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if !isLow { headline(round.event) }
            BombCircle(round: round, avatar: avatar, now: now)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 8) {
                // There is no room for a line below the text field.
                if isLow { headline(round.problem ?? round.event) }
                if let hint = round.hint {
                    Text(hint)
                        .foregroundStyle(Color.smallPrint)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 8)
                }
                if round.role != .watching {
                    BombWordField(round: round, onType: onType, onSend: onSend)
                    if !isLow {
                        // Always there, so nothing moves when it fills.
                        Text(round.problem ?? " ")
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .accessibilityHidden(round.problem == nil)
                    }
                }
            }
            .frame(maxWidth: 480)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .sensoryFeedback(trigger: ownTurn) { _, turn in turn == nil ? nil : .warning }
        .sensoryFeedback(.error, trigger: round.refusals)
        .onChange(of: round.moment, initial: true) {
            let letters = round.role == .hasBomb ? BombFace.spoken(round.turn.combo) : nil
            let text = [round.event, round.headline, letters].compactMap { $0 }.joined(separator: ". ")
            AccessibilityNotification.Announcement(text).post()
        }
        .onChange(of: round.refusals) {
            if let problem = round.problem { AccessibilityNotification.Announcement(problem).post() }
        }
        // Nobody touches the screen while the others are thinking.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// Who has the bomb, and what just happened.
    private func headline(_ detail: String?) -> some View {
        VStack(spacing: 2) {
            Text(round.headline)
                .font(.title2.bold())
                .foregroundStyle(round.role == .hasBomb ? .red : .primary)
            Text(detail ?? "Round \(round.number)")
                .font(.subheadline)
                .foregroundStyle(Color.smallPrint)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// There for the whole round, so the keyboard stays up while the bomb is elsewhere.
private struct BombWordField: View {
    let round: WordBombContent.Round
    let onType: (String) -> Void
    let onSend: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasBomb: Bool { round.role == .hasBomb }
    private var canSend: Bool {
        hasBomb && !round.isSending && !round.typed.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 8) {
            GameTextField(
                text: round.typed,
                placeholder: hasBomb ? "Word with \(round.turn.combo.uppercased())" : "Wait for the bomb…",
                onType: onType, onSend: onSend
            )
            Button(action: onSend) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .frame(width: 44, height: 44)
            }
            .disabled(!canSend)
            .accessibilityLabel("Send word")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 52)
        .background(Color.appSurface, in: shape)
        .overlay {
            shape.strokeBorder(round.problem != nil ? Color.red : hasBomb ? .accentColor : .clear, lineWidth: 2)
        }
        .keyframeAnimator(initialValue: CGFloat(0), trigger: round.refusals) { [reduceMotion] view, shift in
            view.offset(x: reduceMotion ? 0 : shift)
        } keyframes: { _ in
            LinearKeyframe(-10, duration: 0.05)
            LinearKeyframe(10, duration: 0.07)
            LinearKeyframe(-6, duration: 0.07)
            LinearKeyframe(6, duration: 0.06)
            LinearKeyframe(0, duration: 0.07)
        }
    }
}

/// Unlike `TextField`, its Send key leaves the keyboard open, so no time is lost after a word that
/// wasn't taken.
struct GameTextField: UIViewRepresentable {
    let text: String
    let placeholder: String
    var capitalization = UITextAutocapitalizationType.allCharacters
    let onType: (String) -> Void
    let onSend: () -> Void

    /// Opens the keyboard as soon as it is on screen.
    final class Field: UITextField {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: GameTextField

        init(_ parent: GameTextField) { self.parent = parent }

        @objc func changed(_ field: UITextField) { parent.onType(field.text ?? "") }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSend()
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .editingChanged)
        field.font = .preferredFont(forTextStyle: .title3)
        field.adjustsFontForContentSizeCategory = true
        field.autocapitalizationType = capitalization
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.inlinePredictionType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.keyboardType = .asciiCapable
        field.returnKeyType = .send
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        if field.placeholder != placeholder { field.placeholder = placeholder }
    }
}

// MARK: - The bomb

private enum BombColor {
    static let body = Color(red: 0.137, green: 0.149, blue: 0.169)
    static let fuse = Color(red: 1, green: 0.69, blue: 0.18)
    static let hurry = Color(red: 1, green: 0.353, blue: 0.235)
}

/// Everyone in the round around the bomb, on an oval as large as there is room for.
private struct BombCircle: View {
    let round: WordBombContent.Round
    let avatar: (String) -> MessageSenderAvatar
    let now: () -> Int

    /// The names of this many people fit below their pictures.
    private static let namedPlayers = 8
    private static let maxRadius: CGFloat = 220

    @ScaledMetric(relativeTo: .caption2) private var nameHeight: CGFloat = 34

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                // Next to the keyboard in landscape there is only room for the bomb.
                if size.height < 140 {
                    bomb(max(min(size.width, size.height), 0))
                } else {
                    circle(in: size)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    @ViewBuilder
    private func circle(in size: CGSize) -> some View {
        let count = round.players.count
        let hasNames = count <= Self.namedPlayers && size.height >= 260
        let below = hasNames ? nameHeight : 12
        // On a circle this large, neighbors don't touch.
        let shorter = min(size.width, size.height - below)
        let picture = min(max(shorter * min(0.2, 2.2 / CGFloat(count + 2)), 22), 64)
        let across = min(max((size.width - picture - 8) / 2, 0), Self.maxRadius)
        let down = min(max((size.height - picture - below) / 2, 0), Self.maxRadius)
        ForEach(Array(round.players.enumerated()), id: \.element.id) { index, player in
            let angle = 2 * Double.pi * Double(index) / Double(max(count, 1)) - .pi / 2
            BombPlayerView(player: player, avatar: avatar(player.id), size: picture, hasName: hasNames)
                .offset(x: across * cos(angle), y: down * sin(angle))
        }
        // Clear of what is below the picture at the top.
        let room = min((min(across, down) - picture / 2) * 1.7, down * 2 - picture - below - 6)
        bomb(min(max(room, 56), 210))
    }

    private func bomb(_ size: CGFloat) -> some View {
        BombFace(turn: round.turn, last: round.last, size: size, now: now)
    }
}

private struct BombPlayerView: View {
    let player: BombPlayer
    let avatar: MessageSenderAvatar
    let size: CGFloat
    let hasName: Bool

    var body: some View {
        VStack(spacing: 2) {
            BombAvatar(avatar: avatar, size: max(size - 8, 1))
                .padding(4)
                .overlay { Circle().strokeBorder(player.hasBomb ? BombColor.hurry : .clear, lineWidth: 3) }
                .animation(.easeOut(duration: 0.2), value: player.hasBomb)
            if let lives = player.lives {
                HStack(spacing: 3) {
                    ForEach(0..<WordBomb.lives, id: \.self) { index in
                        Circle()
                            .fill(index < lives ? Color.red : .primary.opacity(0.2))
                            .frame(width: 6, height: 6)
                    }
                }
            }
            if hasName {
                Text(player.name)
                    .font(.caption2.weight(player.hasBomb ? .bold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 76)
            }
        }
        .opacity(player.lives == 0 ? 0.35 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(player.spoken)
    }
}

/// The letters, inside a ring that burns down.
private struct BombFace: View {
    let turn: BombTurn
    let last: BombEvent?
    let size: CGFloat
    let now: () -> Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func spoken(_ combo: String) -> String {
        "The letters are \(combo.uppercased().map(String.init).joined(separator: " "))"
    }

    var body: some View {
        TimelineView(.animation) { _ in
            let time = now()
            let left = min(max(Double(turn.endsAt - time) / Double(max(turn.endsAt - turn.startsAt, 1)), 0), 1)
            let isHurry = left < WordBomb.hurryShare
            let face = face(at: time)
            // Trembles once it gets close.
            let beat = isHurry && left > 0 && !reduceMotion ? sin(Double(time % 100_000) / 60) * 0.03 : 0
            ZStack {
                ring(left: left, color: isHurry ? BombColor.hurry : BombColor.fuse)
                Text(verbatim: face)
                    // As large as fits, whatever text size the device is set to.
                    .font(.system(size: size * min(0.34, 0.95 / Double(max(face.count, 1))), weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(width: size, height: size)
            .scaleEffect(1 + beat)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(turn.combo))
    }

    private func face(at time: Int) -> String {
        let wait = turn.startsAt - time
        // The first turn of a round counts down; after a bang there is a moment to look at it.
        if wait > 0, last == nil { return "\((wait + 999) / 1_000)" }
        if wait > 0, last?.isBoom == true { return "💥" }
        return turn.combo.uppercased()
    }

    private func ring(left: Double, color: Color) -> some View {
        Canvas { context, canvas in
            let side = min(canvas.width, canvas.height)
            let stroke = side * 0.07
            let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            let radius = side / 2 - stroke / 2
            func dot(_ at: CGPoint, _ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
            }
            context.fill(dot(center, side / 2 - stroke * 1.4), with: .color(BombColor.body))
            context.stroke(dot(center, radius), with: .color(color.opacity(0.2)), lineWidth: stroke)
            guard left > 0 else { return }
            let end = Angle.degrees(-90 + 360 * left)
            var burning = Path()
            burning.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: end, clockwise: false)
            context.stroke(burning, with: .color(color), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
            let spark = CGPoint(x: center.x + radius * cos(end.radians), y: center.y + radius * sin(end.radians))
            context.fill(dot(spark, stroke * 0.55), with: .color(.white))
        }
    }
}

/// A flash and a buzz each time the bomb goes off, but not for a bang from before the screen opened.
private struct Bang: View {
    let moment: BombMoment?

    @State private var turn: Int?

    var body: some View {
        ZStack {
            if let turn { BangFlash().id(turn) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(.impact(weight: .heavy), trigger: turn)
        .onChange(of: moment) { old, new in
            if old != nil, let new, new.isBoom { turn = new.turn }
        }
    }
}

private struct BangFlash: View {
    @State private var grown: Double = 0

    var body: some View {
        BangSparks(grown: grown)
            .frame(width: 460, height: 460)
            .onAppear {
                withAnimation(.easeOut(duration: 0.7)) { grown = 1 }
            }
    }
}

private struct BangSparks: View, Animatable {
    var grown: Double

    var animatableData: Double {
        get { grown }
        set { grown = newValue }
    }

    var body: some View {
        Canvas { context, size in
            guard grown < 1 else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = 100 * (0.4 + 1.6 * grown)
            func dot(_ x: Double, _ y: Double, _ radius: Double) -> Path {
                Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
            }
            context.fill(dot(center.x, center.y, radius), with: .color(BombColor.hurry.opacity(0.7 * (1 - grown))))
            context.fill(dot(center.x, center.y, radius * 0.6), with: .color(BombColor.fuse.opacity(0.9 * (1 - grown))))
            for spark in 0..<12 {
                let angle = 2 * Double.pi * Double(spark) / 12
                context.fill(
                    dot(center.x + radius * 1.1 * cos(angle), center.y + radius * 1.1 * sin(angle), 8),
                    with: .color(BombColor.fuse.opacity(1 - grown))
                )
            }
        }
    }
}
