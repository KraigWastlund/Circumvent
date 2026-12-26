import SwiftUI

/// Gem Blitz opened from the thread. It covers the screen, so swiping gems down can't pull a
/// sheet away, and the board gets all the room there is on an iPad.
struct GemBlitzCover: View {
    let followed: FollowedGame?
    let uid: String
    let name: (String) -> String?
    /// Starts listening to the game's card and returns how to stop.
    let listenToCard: (@escaping (Message?) -> Void) -> () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var play: GemBlitzPlay

    init(
        play: GemBlitzPlay, followed: FollowedGame?, uid: String, name: @escaping (String) -> String?,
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
            GemBlitzScreen(
                content: GemBlitzContent(play: play, followed: followed, uid: uid, name: name), play: play
            )
            .navigationTitle(GemBlitz.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The moves are kept, so closing never needs a question.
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
struct GemBlitzScreen: View {
    let content: GemBlitzContent
    let play: GemBlitzPlay

    var body: some View {
        Group {
            switch content {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready(let ready):
                GemBlitzReadyView(ready: ready, onPlay: play.play)
            case .playing:
                GemPlayingView(play: play)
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
                GemBlitzResultsView(results: results)
            case .message(let message):
                ContentUnavailableView(message, systemImage: GameMode.gemBlitz.symbol)
            }
        }
        .appScreenBackground()
        .sensoryFeedback(.success, trigger: play.own != nil && play.movesLeft == 0) { _, isDone in isDone }
    }
}

private struct GemBlitzReadyView: View {
    let ready: GemBlitzContent.Ready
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
                    Text("Swap neighboring gems to line up three or more of the same. You have \(GemGame.movesPerGame) moves, and everyone in this chat gets the same board.")
                    legend(Gem(color: 4, action: .clearsRow), "Four in a line make a striped gem, which clears a whole row or column")
                    legend(Gem(color: 3, action: .bomb), "An L or T makes a bomb, which clears the gems around it")
                    legend(.colorBomb, "Five in a line make a color bomb. Swap it with a gem to clear every gem of that color")
                    Text("Gems that fall into place and match by themselves count double, then triple, and so on.")
                    Text("There's no timer, and you can leave and come back on this device. The game stays open for a day. You see everyone's scores once you have finished.")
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

    private func legend(_ gem: Gem, _ text: String) -> some View {
        HStack(spacing: 12) {
            GemView(gem: gem)
                .frame(width: 34, height: 34)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Gems

extension Gem {
    static let colorNames = ["Red circle", "Orange hexagon", "Yellow star", "Green triangle", "Blue square", "Purple diamond"]

    /// For VoiceOver.
    var spoken: String {
        guard let color else { return "Color bomb" }
        let name = Self.colorNames[color]
        switch action {
        case .plain, .colorBomb: return name
        case .clearsRow: return "\(name), clears its row"
        case .clearsColumn: return "\(name), clears its column"
        case .bomb: return "\(name), bomb"
        }
    }

    /// Top and bottom of each gem.
    fileprivate static let fills: [(Color, Color)] = [
        (0xFF6B6B, 0xD81E3A), (0xFFB35C, 0xE8640C), (0xFFE873, 0xE9AE00),
        (0x6EE58A, 0x16963F), (0x6CC4FF, 0x1B66DB), (0xCF93FF, 0x7E2FCB),
    ].map { (rgb($0), rgb($1)) }

    private static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The outline of a gem. Every color has its own, so they can be told apart without color. The same
/// as on Android.
private struct GemShape: Shape {
    let color: Int

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let square = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        switch color {
        case 0:
            return Path(ellipseIn: square.insetBy(dx: side * 0.04, dy: side * 0.04))
        case 1:
            return polygon([(0.27, 0.07), (0.73, 0.07), (0.98, 0.5), (0.73, 0.93), (0.27, 0.93), (0.02, 0.5)], in: square)
        case 2:
            return polygon((0..<10).map { point in
                let angle = Double(point) * .pi / 5 - .pi / 2
                let radius = point.isMultiple(of: 2) ? 0.53 : 0.27
                return (0.5 + cos(angle) * radius, 0.53 + sin(angle) * radius)
            }, in: square)
        case 3:
            return polygon([(0.5, 0.06), (0.98, 0.9), (0.02, 0.9)], in: square)
        case 4:
            return Path(roundedRect: square.insetBy(dx: side * 0.08, dy: side * 0.08), cornerRadius: side * 0.16)
        default:
            return polygon([(0.5, 0), (0.94, 0.5), (0.5, 1), (0.06, 0.5)], in: square)
        }
    }

    private func polygon(_ points: [(Double, Double)], in rect: CGRect) -> Path {
        Path { path in
            path.addLines(points.map { CGPoint(x: rect.minX + $0.0 * rect.width, y: rect.minY + $0.1 * rect.height) })
            path.closeSubpath()
        }
    }
}

/// One gem, as large as the space it gets. Without shadows or blurs: 64 of them move at once.
struct GemView: View {
    let gem: Gem

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            if let color = gem.color {
                let shape = GemShape(color: color)
                let (top, bottom) = Gem.fills[color]
                shape
                    .fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
                    .overlay { mark(side: side).frame(width: side, height: side).clipShape(shape) }
                    // Rounds the corners as well.
                    .overlay { shape.stroke(bottom, style: StrokeStyle(lineWidth: side * 0.07, lineJoin: .round)) }
                    .overlay {
                        // Would cut through the marks of special gems.
                        if gem.action == .plain {
                            shape
                                .stroke(.white.opacity(0.45), style: StrokeStyle(lineWidth: side * 0.035, lineJoin: .round))
                                .scaleEffect(0.84)
                        }
                    }
            } else {
                colorBomb(side: side)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func mark(side: CGFloat) -> some View {
        switch gem.action {
        case .plain, .colorBomb:
            EmptyView()
        case .clearsRow:
            VStack(spacing: side * 0.11) { stripes(side) }
        case .clearsColumn:
            HStack(spacing: side * 0.11) { stripes(side) }
        case .bomb:
            ZStack {
                Circle().fill(.black.opacity(0.55)).frame(width: side * 0.6)
                Circle().strokeBorder(.white, lineWidth: side * 0.08).frame(width: side * 0.6)
                Circle().fill(.white).frame(width: side * 0.2)
            }
        }
    }

    private func stripes(_ side: CGFloat) -> some View {
        let isRow = gem.action == .clearsRow
        return ForEach(0..<3, id: \.self) { _ in
            Rectangle()
                .fill(.white.opacity(0.92))
                .frame(width: isRow ? side : side * 0.1, height: isRow ? side * 0.1 : side)
        }
    }

    private func colorBomb(side: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(RadialGradient(
                    colors: [Color(white: 0.42), Color(white: 0.08)], center: .topLeading, startRadius: 0, endRadius: side
                ))
            Circle().strokeBorder(.white.opacity(0.7), lineWidth: side * 0.04)
            ForEach(0..<Gem.colorCount, id: \.self) { color in
                Circle()
                    .fill(Gem.fills[color].0)
                    .frame(width: side * 0.2)
                    .offset(y: -side * 0.29)
                    .rotationEffect(.degrees(Double(color) * 60))
            }
        }
    }
}

// MARK: - Playing

private struct GemPlayingView: View {
    let play: GemBlitzPlay

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // A phone on its side has no room for the score above the board.
        let isLow = verticalSizeClass == .compact
        let layout = isLow ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 16))
        layout {
            header(isLow: isLow)
                .frame(maxWidth: isLow ? 180 : 680)
            GemBoardView(play: play)
                .frame(maxWidth: 680, maxHeight: 680)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isLow ? 6 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sensoryFeedback(trigger: play.pulse) { _, pulse in
            // Stronger with every cascade.
            .impact(weight: pulse.cascade > 1 ? .medium : .light, intensity: min(1, 0.5 + 0.15 * Double(pulse.cascade)))
        }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.5), trigger: play.refusals)
    }

    private func header(isLow: Bool) -> some View {
        let layout = isLow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .top))
        return layout {
            figure("Score", GemBlitzText.number(play.score), value: play.score, alignment: .leading)
            if !isLow { Spacer(minLength: 8) }
            Text("Cascade ×\(max(2, play.cascade))")
                .font(.headline)
                .foregroundStyle(Color.onAccentFill)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.accentFill, in: Capsule())
                .scaleEffect(play.cascade > 1 ? 1 : 0.6)
                .opacity(play.cascade > 1 ? 1 : 0)
                .accessibilityHidden(true)
            if !isLow { Spacer(minLength: 8) }
            figure("Moves Left", "\(play.movesLeft)", value: play.movesLeft, alignment: isLow ? .leading : .trailing)
        }
    }

    private func figure(_ title: String, _ text: String, value: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(Color.smallPrint)
            Text(text)
                .font(.system(.largeTitle, design: .rounded).bold())
                .monospacedDigit()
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

private struct GemBoardView: View {
    let play: GemBlitzPlay

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// This touch has already swapped something, so the rest of it does nothing.
    @State private var hasSwiped = false

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let cell = side / CGFloat(GemGame.size)
            let shape = RoundedRectangle(cornerRadius: cell * 0.3, style: .continuous)
            ZStack {
                GemBoardBackground()
                ForEach(play.tiles) { tile in
                    tileView(tile, cell: cell)
                }
                if play.isReshuffling {
                    Text("No moves left. Shuffling…")
                        .font(.headline)
                        .transition(.opacity)
                }
            }
            .frame(width: side, height: side)
            // New gems come from behind the top edge.
            .clipShape(shape)
            .overlay {
                ForEach(play.popups) { popup in
                    GemPopupView(popup: popup, cell: cell)
                        .position(
                            // Whole numbers of points fit next to the edges too.
                            x: min(max(popup.column * cell, cell * 1.2), side - cell * 1.2), y: popup.row * cell
                        )
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .contentShape(shape)
            .gesture(touch(cell: cell))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Board")
    }

    private func tileView(_ tile: GemTile, cell: CGFloat) -> some View {
        let isSelected = play.selected == tile.cell
        let (row, column) = (GemGame.row(tile.cell), GemGame.column(tile.cell))
        return GemView(gem: tile.gem)
            .padding(cell * 0.11)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: cell * 0.2, style: .continuous)
                        .fill(Color.primary.opacity(0.14))
                        .strokeBorder(Color.primary, lineWidth: 2)
                }
            }
            .frame(width: cell, height: cell)
            .scaleEffect(tile.isCleared ? 0.1 : isSelected ? 1.06 : 1)
            .opacity(tile.isCleared ? 0 : 1)
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel(tile.gem.spoken)
            .accessibilityValue("Row \(row + 1), column \(column + 1)")
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { play.tap(tile.cell) }
            .accessibilitySortPriority(Double(-tile.cell))
            .position(x: (CGFloat(column) + 0.5) * cell, y: (CGFloat(row) + 0.5) * cell)
            .animation(.snappy(duration: 0.15), value: isSelected)
            .transition(.asymmetric(
                insertion: reduceMotion || tile.fallRows == 0
                    ? .opacity : .offset(y: -CGFloat(tile.fallRows) * cell),
                removal: .identity
            ))
    }

    /// A swipe swaps as soon as its direction is clear. A touch that stays put is a tap.
    private func touch(cell: CGFloat) -> some Gesture {
        func cellAt(_ point: CGPoint) -> Int? {
            let (row, column) = (Int((point.y / cell).rounded(.down)), Int((point.x / cell).rounded(.down)))
            let places = 0..<GemGame.size
            return places.contains(row) && places.contains(column) ? row * GemGame.size + column : nil
        }
        return DragGesture(minimumDistance: 0)
            .onChanged { value in
                let (x, y) = (value.translation.width, value.translation.height)
                guard !hasSwiped, max(abs(x), abs(y)) > cell * 0.35, let start = cellAt(value.startLocation) else { return }
                hasSwiped = true
                if abs(x) > abs(y) {
                    play.swipe(start, rows: 0, columns: x > 0 ? 1 : -1)
                } else {
                    play.swipe(start, rows: y > 0 ? 1 : -1, columns: 0)
                }
            }
            .onEnded { value in
                if !hasSwiped, let cell = cellAt(value.startLocation) { play.tap(cell) }
                hasSwiped = false
            }
    }
}

/// The squares behind the gems. Never changes while playing, so it's drawn once.
private struct GemBoardBackground: View {
    var body: some View {
        Canvas { context, size in
            let cell = size.width / CGFloat(GemGame.size)
            for index in 0..<GemGame.size * GemGame.size where (GemGame.row(index) + GemGame.column(index)).isMultiple(of: 2) {
                let square = CGRect(
                    x: CGFloat(GemGame.column(index)) * cell, y: CGFloat(GemGame.row(index)) * cell, width: cell, height: cell
                )
                context.fill(Path(square), with: .color(.primary.opacity(0.05)))
            }
        }
        .background(Color.appSurface)
        .accessibilityHidden(true)
    }
}

/// "+180", or "+360 ×2" in a cascade, which floats up and fades.
private struct GemPopupView: View {
    let popup: GemPopup
    let cell: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUp = false
    @State private var isGone = false

    var body: some View {
        Text("+\(GemBlitzText.number(popup.points))\(popup.cascade > 1 ? " ×\(popup.cascade)" : "")")
            .font(.system(size: cell * (popup.cascade > 1 ? 0.62 : 0.52), weight: .heavy, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, cell * 0.2)
            .padding(.vertical, cell * 0.06)
            .background(.black.opacity(0.7), in: Capsule())
            .fixedSize()
            .scaleEffect(isUp || reduceMotion ? 1 : 0.5)
            .offset(y: isUp && !reduceMotion ? -cell * 0.7 : 0)
            .opacity(isGone ? 0 : 1)
            .onAppear {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { isUp = true }
                withAnimation(.easeIn(duration: 0.3).delay(0.55)) { isGone = true }
            }
    }
}

// MARK: - Results

/// Also for 2048 Sprint.
struct GemBlitzResultsView: View {
    let results: GemBlitzContent.Results
    /// Under the "Scores" title.
    var scoresNote: String?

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
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Scores")
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if let scoresNote {
                            Text(scoresNote)
                                .foregroundStyle(Color.smallPrint)
                        }
                        PlayerScoreList(scores: results.scores)
                            .modifier(GameResultPanel())
                    }
                }
            }
            .frame(maxWidth: 600, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding()
        }
    }
}
