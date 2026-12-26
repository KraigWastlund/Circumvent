import SwiftUI

/// 2048 Sprint opened from the thread. It covers the screen, so swiping down can't pull a sheet away.
/// Closing it doesn't stop the time.
struct Sprint2048Cover: View {
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: Sprint2048Play

    init(
        play: Sprint2048Play, followed: FollowedGame?, uid: String, name: @escaping (String) -> String?,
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
            Sprint2048Screen(
                content: Sprint2048Content(play: play, followed: followed, uid: uid, name: name), play: play
            )
            .navigationTitle(Sprint2048.title)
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
struct Sprint2048Screen: View {
    let content: Sprint2048Content
    let play: Sprint2048Play

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                SprintReadyView(ready: ready, onPlay: play.play)
            case .playing:
                SprintPlayingView(play: play)
            case .sending:
                ProgressView("Sending your score…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .sendFailed(let message):
                ContentUnavailableView {
                    Label("Your Score Wasn't Sent", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\(message) Your moves are kept on this device.")
                        .foregroundStyle(Color.smallPrint)
                } actions: {
                    Button("Try Again", action: play.retrySending)
                        .buttonStyle(.accentProminent)
                }
            case .results(let results):
                GemBlitzResultsView(results: results, scoresNote: "With everyone's highest tile")
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.sprint2048.symbol)
            }
        }
        .appScreenBackground()
        .sensoryFeedback(trigger: play.phase) { old, new in
            switch (old, new) {
            case (.playing, .stuck), (.playing, .sending): return .impact(weight: .heavy)
            case (.sending, .results): return .success
            default: return nil
            }
        }
    }
}

private struct SprintReadyView: View {
    let ready: Sprint2048Content.Ready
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
                    Text("Everyone in this chat plays the same board, with the same new tiles. You have \(Sprint2048.minutes) minutes to score as much as you can, and the game stays open for a day.")
                    Text("Swipe up, down, left or right to slide all tiles. Two tiles with the same number become one, and you score its number. It's over early when no move is left.")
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

// MARK: - Tiles

/// Every tile has its own color, from light to dark and then gold. The same in light and dark mode,
/// and as on Android.
private struct SprintTileColors {
    let fill: Color
    let number: Color

    init(_ value: Int) {
        let fills = [
            2: 0xEEE4DA, 4: 0xECDCB9, 8: 0xF5B47C, 16: 0xF79A68, 32: 0xDD5438, 64: 0xBE3219,
            128: 0xF3DB86, 256: 0xF2D266, 512: 0xF0C847, 1024: 0xEDBE2B, 2048: 0xE8B100,
        ]
        fill = Self.rgb(fills[value] ?? 0x5B3E99)
        number = value == 32 || value == 64 || fills[value] == nil ? .white : Self.rgb(0x3B332B)
    }

    private static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The highest tile someone reached, beside their score.
struct SprintTileBadge: View {
    let value: Int

    var body: some View {
        let colors = SprintTileColors(value)
        Text(verbatim: "\(value)")
            .font(.caption.bold())
            .monospacedDigit()
            .foregroundStyle(colors.number)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(colors.fill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

private struct SprintTileView: View {
    let tile: SprintTile
    let cell: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// A new tile grows.
    @State private var isGrown = false

    /// Long numbers are smaller, so they fit.
    private var fontShare: CGFloat {
        switch tile.value {
        case ..<100: return 0.46
        case ..<1000: return 0.38
        case ..<10_000: return 0.3
        default: return 0.24
        }
    }

    var body: some View {
        let colors = SprintTileColors(tile.value)
        Text(verbatim: "\(tile.value)")
            // As large as the tile lets it be, whatever the text size.
            .font(.system(size: cell * fontShare, weight: .bold, design: .rounded))
            .foregroundStyle(colors.number)
            .lineLimit(1)
            .frame(width: cell * 0.91, height: cell * 0.91)
            .background(colors.fill, in: RoundedRectangle(cornerRadius: cell * 0.12, style: .continuous))
            // Merged tiles swell for a moment.
            .phaseAnimator([1, reduceMotion ? 1 : 1.14], trigger: tile.merges) { content, scale in
                content.scaleEffect(scale)
            } animation: { _ in
                .easeInOut(duration: 0.07)
            }
            .scaleEffect(isGrown || reduceMotion ? 1 : 0.2)
            .opacity(isGrown ? 1 : 0)
            .onAppear {
                withAnimation(.easeOut(duration: 0.12)) { isGrown = true }
            }
    }
}

// MARK: - Playing

private struct SprintPlayingView: View {
    /// How far a finger goes before it's clear which way.
    private static let swipeDistance: CGFloat = 24

    let play: Sprint2048Play

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Where the touch began that already made its move. The rest of it does nothing.
    @State private var doneTouch: CGPoint?

    var body: some View {
        // A phone on its side has no room for the numbers above the board.
        let isLow = verticalSizeClass == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 16))
        layout {
            VStack(spacing: 12) {
                GameCounters(secondsLeft: play.secondsLeft, score: play.score)
                if isLow { hint }
            }
            .frame(maxWidth: isLow ? 220 : 560)
            SprintBoardView(play: play)
                .frame(maxWidth: 560)
            if !isLow { hint }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isLow ? 6 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A swipe counts anywhere, so the hand doesn't have to cover the tiles.
        .contentShape(Rectangle())
        .gesture(swipe)
        // Swiping up from the bottom edge would leave the app.
        .defersSystemGestures(on: .vertical)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(trigger: play.pulse) { _, pulse in
            Self.feedback(for: pulse)
        }
        .onChange(of: play.secondsLeft) { _, seconds in
            // Every second would drown out everything else.
            if [60, 30, 10].contains(seconds) {
                AccessibilityNotification.Announcement("\(seconds) seconds left").post()
            }
        }
        .onChange(of: play.phase) { _, phase in
            if phase == .stuck { AccessibilityNotification.Announcement("No moves left").post() }
        }
    }

    /// Stronger for higher tiles.
    private static func feedback(for pulse: Sprint2048Play.Pulse) -> SensoryFeedback {
        guard pulse.merged > 0 else { return .selection }
        let intensity: Double = 0.4 + 0.07 * log2(Double(pulse.merged))
        return .impact(weight: pulse.merged >= 128 ? .medium : .light, intensity: min(1, intensity))
    }

    private var hint: some View {
        let isStuck = play.phase == .stuck
        return Text(isStuck ? "No moves left!" : "Swipe to slide the tiles")
            .font(isStuck ? .headline : .body)
            .foregroundStyle(isStuck ? Color.primary : .smallPrint)
            .multilineTextAlignment(.center)
    }

    /// Makes its move as soon as the direction is clear, not only when the finger lifts.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard doneTouch != value.startLocation,
                      let move = SprintMove(value.translation, atLeast: Self.swipeDistance) else { return }
                doneTouch = value.startLocation
                play.slide(move)
            }
            .onEnded { _ in doneTouch = nil }
    }
}

extension SprintMove {
    /// Nil while a swipe is too short to tell.
    init?(_ translation: CGSize, atLeast distance: CGFloat) {
        let (x, y) = (translation.width, translation.height)
        guard max(abs(x), abs(y)) >= distance else { return nil }
        if abs(x) > abs(y) {
            self = x > 0 ? .right : .left
        } else {
            self = y > 0 ? .down : .up
        }
    }
}

/// The 4 by 4 tiles, as large as there is room.
private struct SprintBoardView: View {
    let play: Sprint2048Play

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let cell = side / CGFloat(SprintGame.size)
            ZStack {
                ForEach(0..<SprintGame.size * SprintGame.size, id: \.self) { place in
                    RoundedRectangle(cornerRadius: cell * 0.12, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: cell * 0.91, height: cell * 0.91)
                        .position(middle(of: place, cell: cell))
                }
                ForEach(play.tiles) { tile in
                    SprintTileView(tile: tile, cell: cell)
                        .position(middle(of: tile.cell, cell: cell))
                        .transition(.identity)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        // Read as a whole: single tiles would be gone after every move.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Board")
        .accessibilityValue(spoken)
        .accessibilityAction(named: "Slide Up") { play.slide(.up) }
        .accessibilityAction(named: "Slide Down") { play.slide(.down) }
        .accessibilityAction(named: "Slide Left") { play.slide(.left) }
        .accessibilityAction(named: "Slide Right") { play.slide(.right) }
    }

    private var spoken: String {
        // Observes the tiles, so this changes with them.
        play.tiles.isEmpty ? "" : SprintText.spoken(play.game?.board ?? [])
    }

    private func middle(of cell: Int, cell size: CGFloat) -> CGPoint {
        CGPoint(
            x: (CGFloat(SprintGame.column(cell)) + 0.5) * size, y: (CGFloat(SprintGame.row(cell)) + 0.5) * size
        )
    }
}
