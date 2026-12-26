import FirebaseFirestore
import Foundation
import Observation

/// Quick Draw: one person draws a secret word, and everyone else in the chat watches and guesses,
/// live. The server keeps the word, the time and the points (`firebase/functions/src/quickDraw.ts`).
enum QuickDraw {
    static let title = "Doodle Guess"
    /// How long a drawing takes. The same as `DRAW_MS` in `quickDraw.ts`.
    static let drawSeconds = 45
    /// Coordinates go from 0 to this across the square canvas, on every device.
    static let canvasSize = 1_000
    /// Of the canvas. Keep both the same as on Android.
    static let lineWidth = 0.014
    static let eraserWidth = 0.06
    /// The longest guess the server takes.
    static let maxGuessLength = 40
    /// Two numbers for each point; the rules take 200.
    static let maxPartNumbers = 200

    /// A guess as the server keeps it, so what was typed can be compared with it.
    static func tidy(_ guess: String) -> String {
        guess.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Everyone with the most points; nobody when all have none. The same as `drawWinnersOf` in `quickDraw.ts`.
    static func winners(playedIds: [String], scores: [String: Int]) -> [String] {
        let best = playedIds.map { scores[$0, default: 0] }.max() ?? 0
        return best == 0 ? [] : playedIds.filter { scores[$0] == best }
    }
}

// MARK: - What the server sends

/// The colors to draw with. The names are what is stored.
enum DrawColor: String, CaseIterable, Sendable {
    case black, red, orange, yellow, green, blue, purple, brown
    /// Not a color to choose: a wider line that looks like the canvas. A stroke like any other, so it can be undone.
    case eraser = "white"

    /// The ones to choose from.
    static let pens = allCases.filter { $0 != .eraser }

    var name: String { rawValue.capitalized }

    /// The canvas is white in dark mode too, so these look the same to everyone. The same as on Android.
    var hex: Int {
        switch self {
        case .black: return 0x1C1C1E
        case .red: return 0xE53935
        case .orange: return 0xFB8C00
        case .yellow: return 0xFDD835
        case .green: return 0x43A047
        case .blue: return 0x1E88E5
        case .purple: return 0x8E24AA
        case .brown: return 0x795548
        case .eraser: return 0xFFFFFF
        }
    }

    /// Of the canvas.
    var lineWidth: Double { self == .eraser ? QuickDraw.eraserWidth : QuickDraw.lineWidth }
}

/// `live` in the document of a game of Quick Draw: what the whole chat may know about how it stands.
struct DrawLive: Equatable, Sendable {
    enum Phase: String, Sendable {
        /// In the lobby, and later for a second person.
        case waiting
        case drawing
        /// Shows the word before the next round.
        case reveal
    }

    var phase = Phase.waiting
    /// 1 for the first; 0 before it.
    var round = 0
    var rounds = 10
    var scores: [String: Int] = [:]
    /// Nil while waiting.
    var drawerId: String?
    /// When this phase is over, in milliseconds on the server's clock.
    var endsAt = 0
    /// How many letters each word has.
    var lengths: [Int] = []
    /// Only in the reveal, as are the next two.
    var word: String?
    /// Nil when nobody guessed it.
    var winnerId: String?
    /// What the round brought.
    var points: [String: Int] = [:]
    /// Nil after the lobby, and until someone has joined.
    var lobby: DrawLobby?

    /// Before the first round.
    var isLobby: Bool { phase == .waiting && round == 0 }

    func isDrawn(by uid: String) -> Bool { phase == .drawing && drawerId == uid }
}

extension DrawLive {
    init?(data: Any?) {
        guard let data = data as? [String: Any],
              let phase = (data["phase"] as? String).flatMap(Phase.init),
              let round = data["round"] as? Int, let rounds = data["rounds"] as? Int,
              let scores = data["scores"] as? [String: Int] else { return nil }
        self.init(
            phase: phase, round: round, rounds: rounds, scores: scores,
            drawerId: data["drawerId"] as? String,
            endsAt: drawMilliseconds(data["endsAt"]) ?? 0,
            lengths: data["lengths"] as? [Int] ?? [],
            word: data["word"] as? String,
            winnerId: data["winnerId"] as? String,
            points: data["points"] as? [String: Int] ?? [:],
            lobby: (data["lobby"] as? [String: Any]).map {
                DrawLobby(host: $0["host"] as? String, here: $0["here"] as? [String] ?? [])
            }
        )
    }
}

/// Everyone who has the game open before it begins.
struct DrawLobby: Equatable, Sendable {
    /// Who starts it. Nil when nobody's app can; then it begins with the second person.
    var host: String?
    /// In the order they came.
    var here: [String]
}

private func drawMilliseconds(_ value: Any?) -> Int? {
    guard let date = (value as? Timestamp)?.dateValue() ?? value as? Date else { return nil }
    return Int((date.timeIntervalSince1970 * 1_000).rounded())
}

/// A piece of a line, which is how the others get to see it grow.
struct StrokePart: Equatable, Sendable {
    var round: Int
    /// A later line has a higher number.
    var stroke: Int
    /// From 0. Each part begins where the last one ended.
    var part: Int
    var color: DrawColor
    /// x and y in turn. A single point is a dot.
    var points: [Int]

    /// Of its document.
    var id: String { "\(round)_\(stroke)_\(part)" }

    var data: [String: Any] {
        ["round": round, "stroke": stroke, "part": part, "color": color.rawValue, "points": points]
    }

    /// In the order they were drawn.
    static func isEarlier(_ first: StrokePart, _ second: StrokePart) -> Bool {
        (first.stroke, first.part) < (second.stroke, second.part)
    }
}

extension StrokePart {
    /// Nil for a line no app would send: the rules can't look at each point.
    init?(data: [String: Any]) {
        guard let round = data["round"] as? Int, let stroke = data["stroke"] as? Int, let part = data["part"] as? Int,
              let color = (data["color"] as? String).flatMap(DrawColor.init),
              let points = data["points"] as? [Int], points.count >= 2, points.count.isMultiple(of: 2),
              points.allSatisfy((0...QuickDraw.canvasSize).contains) else { return nil }
        self.init(round: round, stroke: stroke, part: part, color: color, points: points)
    }
}

/// Someone's guess that wasn't right.
struct WrongGuess: Identifiable, Equatable, Sendable {
    var id: String
    var uid: String
    var text: String
    /// In milliseconds; nil until the server's time is known.
    var at: Int?

    static func isEarlier(_ first: WrongGuess, _ second: WrongGuess) -> Bool {
        (first.at ?? .max, first.id) < (second.at ?? .max, second.id)
    }
}

extension WrongGuess {
    init?(id: String, data: [String: Any]) {
        guard let uid = data["uid"] as? String, let text = data["text"] as? String else { return nil }
        self.init(id: id, uid: uid, text: text, at: drawMilliseconds(data["createdAt"]))
    }
}

/// What someone is typing in the guess box. Only the person who draws gets to see it.
struct GuessDraft: Equatable, Sendable {
    var uid: String
    var text: String

    static func data(round: Int, text: String) -> [String: Any] { ["round": round, "text": text] }
}

extension GuessDraft {
    init?(uid: String, data: [String: Any]) {
        guard let text = data["text"] as? String, !QuickDraw.tidy(text).isEmpty else { return nil }
        self.init(uid: uid, text: text)
    }
}

/// What the app tells `playQuickDraw`.
enum DrawAction: Equatable, Sendable {
    /// Takes a place or gets back to it. The person who draws also gets their word this way.
    case join
    case guess(round: Int, text: String)
    /// The time is up. Does nothing when someone else was faster. In the lobby it says who is still there.
    case next
    /// The host begins the game.
    case start
    /// Closed the game in the lobby, so someone else can be the host at once.
    case leave
}

struct DrawReply: Decodable, Equatable, Sendable {
    /// The server's clock, in milliseconds.
    var now: Int
    var round: Int
    /// Only for the person who draws.
    var word: String?
    /// Nil when the round was over already.
    var correct: Bool?
}

// MARK: - Playing

/// What has been drawn in one round, as this device knows it.
struct DrawCanvas: Equatable, Sendable {
    var round = 0
    var parts: [StrokePart] = []
    /// The server has said what was there. Not before, or new lines could collide with earlier ones.
    var isLoaded = false
    /// This person drew here since the game opened. From then on, this device knows best.
    var isOwn = false
    /// For the next line. Never used again after undoing.
    var nextStroke = 0

    mutating func load(_ stored: [StrokePart]) {
        guard !isOwn else { return }
        parts = stored
        isLoaded = true
        nextStroke = (stored.map(\.stroke).max() ?? -1) + 1
    }

    /// All of the latest line.
    var lastStroke: [StrokePart] {
        guard let last = parts.last else { return [] }
        return parts.filter { $0.stroke == last.stroke }
    }
}

/// What only this device knows about a game of Quick Draw. How the game itself stands is in `DrawLive`.
struct QuickDrawSession: Equatable, Sendable {
    struct Word: Equatable, Sendable {
        var round: Int
        var text: String
    }

    /// Has a place, and everything runs.
    var isJoined = false
    /// This person is the host and tapped Play.
    var isStarting = false
    /// Why this game can't be played; there is nothing to try again.
    var refusal: String?
    /// Why the last thing didn't work.
    var problem: String?
    /// This person's word.
    var word: Word?
    /// Of the drawing time.
    var secondsLeft = QuickDraw.drawSeconds
    var typed = ""
    /// The guess that just wasn't right.
    var missed: String?
    /// How often a guess wasn't right.
    var misses = 0
    /// Of the pen, also while erasing.
    var color = DrawColor.black
    var isErasing = false
    var canvas = DrawCanvas()
    var guesses: [WrongGuess] = []
    /// What the others are typing, while this person draws.
    var drafts: [GuessDraft] = []
    var isDeleted = false
}

/// `GameRepository` in the app.
protocol QuickDrawPlaying: Sendable {
    /// Throws a `GameFailure`.
    func playQuickDraw(chatId: String, gameId: String, action: DrawAction) async throws -> DrawReply
    /// What has been drawn in a round, in the order it was. Ends when it can't be read, as do the guesses.
    func strokes(chatId: String, gameId: String, round: Int) -> AsyncStream<[StrokePart]>
    /// Oldest first.
    func wrongGuesses(chatId: String, gameId: String, round: Int) -> AsyncStream<[WrongGuess]>
    /// What the others are typing right now. The rules let only the person who draws ask.
    func drafts(chatId: String, gameId: String, round: Int) -> AsyncStream<[GuessDraft]>
    /// Doesn't wait: without a connection it goes out later, or never once the round is over. The same for the next three.
    func sendStroke(chatId: String, gameId: String, part: StrokePart)
    func eraseStrokes(chatId: String, gameId: String, parts: [StrokePart])
    /// Shows the person who draws what this one is typing, or with nil nothing any more.
    func setDraft(chatId: String, gameId: String, uid: String, round: Int, text: String?)
    /// Says that this person has the game open, or no longer has. `done` is called once the server knows.
    func setWatching(
        chatId: String, gameId: String, uid: String, isWatching: Bool, done: @escaping @MainActor @Sendable () -> Void
    )
}

/// Plays Quick Draw while its screen shows. Nothing on the server watches the clock, so the app asks
/// it to go on when the time is up; what comes of that arrives in the game's document, like
/// everything the others do.
@MainActor
@Observable
final class QuickDrawPlay {
    /// In milliseconds.
    struct Timing: Sendable {
        /// How often the app says someone is watching; the server forgets them after 40 seconds.
        var watching = 15_000
        /// How often the drawer's line goes out.
        var part = 250
        /// How often what someone types goes out, at most.
        var draft = 200
        var retry = 2_000
        /// Between one device and the next asking to go on, so mostly one asks.
        var nextDevice = 300
        /// A reply this slow tells the time badly.
        var slow = 600
    }

    let chatId: String
    let gameId: String
    let uid: String
    private(set) var session = QuickDrawSession()
    /// The line under the finger, from where its last sent part ended. Not in the session, so that
    /// moving the finger only draws the line again.
    private(set) var pen: StrokePart?

    @ObservationIgnored private let server: QuickDrawPlaying
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let clock: () -> Int
    @ObservationIgnored private var serverClock: ServerClock
    @ObservationIgnored private var cancelCard: (() -> Void)?
    /// Nil until it has loaded.
    @ObservationIgnored private var game: TriviaGame?
    @ObservationIgnored private var isHere = false
    @ObservationIgnored private var joining: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    /// Must reach the server before this person comes back.
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var fetchingWord: Task<Void, Never>?
    @ObservationIgnored private var penTimer: Task<Void, Never>?
    /// What was drawn and guessed in this round.
    @ObservationIgnored private var following: (round: Int, tasks: [Task<Void, Never>])?
    /// What the others type, while this person draws.
    @ObservationIgnored private var followingDrafts: (round: Int, task: Task<Void, Never>)?
    /// The round in which the person who draws sees what this one types.
    @ObservationIgnored private var draftRound: Int?
    /// What they should see, also a guess that is still being judged, and what they were sent last.
    @ObservationIgnored private var draft = ""
    @ObservationIgnored private var sentDraft = ""
    @ObservationIgnored private var draftTimer: Task<Void, Never>?

    private static let mostTurns = 6
    /// A shorter move can't be seen.
    private static let smallestMove = 4

    init(
        chatId: String, gameId: String, uid: String, server: QuickDrawPlaying, timing: Timing = Timing(),
        clock: @escaping () -> Int = ServerClock.uptime, deviceTime: Int = Int(Date().timeIntervalSince1970 * 1_000)
    ) {
        self.chatId = chatId
        self.gameId = gameId
        self.uid = uid
        self.server = server
        self.timing = timing
        self.clock = clock
        serverClock = ServerClock(clock: clock, guess: deviceTime)
    }

    /// Nil also once the game has ended.
    private var live: DrawLive? { game?.isFinished == false ? game?.live : nil }

    /// As in `GamePlay`: the thread stops listening while another chat is on top of it.
    func followCard(_ listen: (@escaping (Message?) -> Void) -> () -> Void) {
        guard cancelCard == nil else { return }
        cancelCard = listen { [weak self] card in
            guard card?.isDeleted == true else { return }
            MainActor.assumeIsolated { self?.wasDeleted() }
        }
    }

    func stopFollowingCard() {
        cancelCard?()
        cancelCard = nil
    }

    private func wasDeleted() {
        session.isDeleted = true
        stop()
    }

    /// The game's document says something new.
    func changed(_ next: TriviaGame?) {
        let before = live
        game = next
        guard let live else {
            // Loading, or over: then the results show.
            if next?.isFinished == true { stop() }
            return
        }
        if !session.isJoined {
            join()
        } else if live != before {
            goOn(live)
        }
    }

    // MARK: Being there

    /// The screen shows, or no longer does. `done` is called once nobody waits for this person to draw.
    func setHere(_ here: Bool, done: @escaping @MainActor @Sendable () -> Void = {}) {
        guard isHere != here else { return done() }
        isHere = here
        if here {
            session.refusal = nil
            session.problem = nil
            join()
            return done()
        }
        penUp()
        let mustSay = session.isJoined && live != nil
        stop()
        if mustSay { leave(done: done) } else { done() }
    }

    private func leave(done: @escaping @MainActor @Sendable () -> Void = {}) {
        guard live?.isLobby == true else { return sayWatching(false, done: done) }
        sayWatching(false)
        leaving = Task {
            // Without a connection the server notices by itself a little later.
            _ = try? await server.playQuickDraw(chatId: chatId, gameId: gameId, action: .leave)
            done()
        }
    }

    /// The host has seen enough people come. The game's document says when it has begun.
    func start() {
        guard !session.isStarting, session.isJoined, live?.isLobby == true else { return }
        session.isStarting = true
        Task {
            _ = await ask(.start)
            session.isStarting = false
        }
    }

    private func sayWatching(_ isWatching: Bool, done: @escaping @MainActor @Sendable () -> Void = {}) {
        server.setWatching(chatId: chatId, gameId: gameId, uid: uid, isWatching: isWatching, done: done)
    }

    private func stop() {
        [joining, watching, timer, fetchingWord, penTimer].forEach { $0?.cancel() }
        following?.tasks.forEach { $0.cancel() }
        following = nil
        stopFollowingDrafts()
        stopSharingDraft()
        joining = nil
        watching = nil
        timer = nil
        fetchingWord = nil
        penTimer = nil
        pen = nil
        session.isJoined = false
        session.isStarting = false
    }

    /// Tries until it works.
    private func join() {
        guard isHere, joining == nil, live != nil, session.refusal == nil, !session.isDeleted else { return }
        joining = Task {
            await leaving?.value
            while !Task.isCancelled, live != nil {
                let askedAt = clock()
                let hasJoined = await ask(.join)
                if Task.isCancelled {
                    // Closed in the meantime, but the server now thinks this person is there.
                    if hasJoined != nil, !isHere, live != nil { leave() }
                    return
                }
                guard hasJoined != nil else {
                    await pause(timing.retry)
                    continue
                }
                // The next reply is faster, and tells the time better.
                if clock() - askedAt > timing.slow { _ = await ask(.join) }
                if Task.isCancelled { return }
                joining = nil
                session.isJoined = true
                keepWatching()
                if let live { goOn(live) }
                return
            }
            // The game can't be read right now. It joins once it can.
            if !Task.isCancelled { joining = nil }
        }
    }

    private func keepWatching() {
        watching = Task {
            while !Task.isCancelled {
                sayWatching(true)
                await pause(timing.watching)
            }
        }
    }

    /// Nil when it didn't work, which the session then says.
    private func ask(_ action: DrawAction) async -> DrawReply? {
        let askedAt = clock()
        do {
            let reply = try await server.playQuickDraw(chatId: chatId, gameId: gameId, action: action)
            serverClock.learn(reply.now, askedAt: askedAt)
            session.problem = nil
            if let word = reply.word { session.word = .init(round: reply.round, text: word) }
            return reply
        } catch {
            // Someone else was faster, or the screen closed.
            if Task.isCancelled { return nil }
            let failure = error as? GameFailure ?? .unknown
            switch failure {
            case .refused(.deleted):
                wasDeleted()
            // The game's document says so too, and then the results show.
            case .refused(.ended):
                session.problem = nil
            // Asking again wouldn't help. Opening the game again tries once more.
            case .refused(.full), .refused(.unavailable), .refused(.notReady), .notAMember, .signedOut:
                session.refusal = failure.message
                stop()
            default:
                session.problem = failure.message
            }
            return nil
        }
    }

    // MARK: Going on

    private func goOn(_ live: DrawLive) {
        followRound(live)
        keepTime(live)
        followDrafts(live)
        keepSharingDraft(live)
        guard live.isDrawn(by: uid), session.word?.round != live.round else { return }
        fetchingWord?.cancel()
        fetchingWord = Task {
            while !Task.isCancelled, session.word?.round != live.round {
                _ = await ask(.join)
                if session.word?.round != live.round { await pause(timing.retry) }
            }
        }
    }

    /// Counts down, and asks for what comes next.
    private func keepTime(_ live: DrawLive) {
        timer?.cancel()
        if live.phase == .waiting {
            timer = Task {
                // In the lobby the server wants to hear who is still there. Later, this is for someone who
                // lost the connection and was forgotten.
                while true {
                    await pause(timing.watching)
                    if Task.isCancelled { return }
                    _ = await ask(.next)
                }
            }
            return
        }
        countDown(live)
        // One after the other, so usually the first one does it for everyone.
        let place = min(game?.playerIds.firstIndex(of: uid) ?? 0, Self.mostTurns)
        timer = Task {
            while !Task.isCancelled {
                let left = live.endsAt - serverClock.now
                countDown(live)
                if left > 0 {
                    await pause(left % 1_000 == 0 ? 1_000 : left % 1_000)
                    continue
                }
                await pause(place * timing.nextDevice)
                if Task.isCancelled { return }
                _ = await ask(.next)
                // Unless the reply said it was too early.
                if live.endsAt <= serverClock.now { await pause(timing.retry) }
            }
        }
    }

    private func countDown(_ live: DrawLive) {
        guard live.phase == .drawing else { return }
        // The time begins a little later than the round, so the word is there first.
        let seconds = min(max((live.endsAt - serverClock.now + 999) / 1_000, 0), QuickDraw.drawSeconds)
        guard seconds != session.secondsLeft else { return }
        // The rules still take the end of a line for a moment.
        if seconds == 0 { penUp() }
        session.secondsLeft = seconds
    }

    private func followRound(_ live: DrawLive) {
        let round = live.phase == .waiting ? nil : live.round
        if !live.isDrawn(by: uid) || round != pen?.round { dropPen() }
        guard round != following?.round else { return }
        following?.tasks.forEach { $0.cancel() }
        following = nil
        // The same round again after a while away keeps everything.
        if (round ?? 0) != session.canvas.round {
            session.canvas = DrawCanvas(round: round ?? 0)
            session.isErasing = false
            session.guesses = []
            session.typed = ""
            session.missed = nil
        }
        guard let round else { return }
        following = (round, [
            Task {
                await keepListening(server.strokes(chatId: chatId, gameId: gameId, round: round)) { session.canvas.load($0) }
            },
            Task {
                await keepListening(server.wrongGuesses(chatId: chatId, gameId: gameId, round: round)) { session.guesses = $0 }
            },
        ])
    }

    private func followDrafts(_ live: DrawLive) {
        guard live.isDrawn(by: uid) else { return stopFollowingDrafts() }
        guard followingDrafts?.round != live.round else { return }
        stopFollowingDrafts()
        followingDrafts = (live.round, Task {
            await keepListening(server.drafts(chatId: chatId, gameId: gameId, round: live.round)) { drafts in
                session.drafts = drafts.filter { $0.uid != uid }
            }
        })
    }

    private func stopFollowingDrafts() {
        followingDrafts?.task.cancel()
        followingDrafts = nil
        if !session.drafts.isEmpty { session.drafts = [] }
    }

    /// Starts again when it fails.
    private func keepListening<Value: Equatable & Sendable>(
        _ stream: @autoclosure () -> AsyncStream<Value>, onChange: (Value) -> Void
    ) async {
        while !Task.isCancelled {
            var last: Value?
            for await value in stream() where !Task.isCancelled && value != last {
                last = value
                onChange(value)
            }
            await pause(timing.retry)
        }
    }

    // MARK: Drawing

    private var canDraw: Bool {
        guard let live, session.isJoined, session.canvas.isLoaded, session.secondsLeft > 0 else { return false }
        return live.isDrawn(by: uid) && live.round == session.canvas.round
    }

    func choose(_ color: DrawColor) {
        session.color = color
        session.isErasing = false
    }

    /// Again for the pen.
    func toggleEraser() { session.isErasing.toggle() }

    /// Coordinates are those of `StrokePart`.
    func penDown(x: Int, y: Int) {
        guard canDraw else { return }
        // A line whose end never came.
        penUp()
        pen = StrokePart(
            round: session.canvas.round, stroke: session.canvas.nextStroke, part: 0,
            color: session.isErasing ? .eraser : session.color, points: [x, y]
        )
        session.canvas.nextStroke += 1
        session.canvas.isOwn = true
        penTimer = Task {
            while true {
                await pause(timing.part)
                if Task.isCancelled { return }
                sendPen()
            }
        }
    }

    func penMove(x: Int, y: Int) {
        guard let points = pen?.points, points.count >= 2 else { return }
        guard abs(x - points[points.count - 2]) + abs(y - points[points.count - 1]) >= Self.smallestMove else { return }
        pen?.points += [x, y]
        if points.count + 4 > QuickDraw.maxPartNumbers { sendPen() }
    }

    func penUp() {
        guard let pen else { return }
        // A tap is a dot.
        if pen.part == 0, pen.points.count == 2 { send(pen) } else { sendPen() }
        dropPen()
    }

    private func dropPen() {
        penTimer?.cancel()
        penTimer = nil
        if pen != nil { pen = nil }
    }

    /// What has been added since the last time.
    private func sendPen() {
        guard let part = pen, part.points.count > 2 else { return }
        send(part)
        pen?.part += 1
        pen?.points = Array(part.points.suffix(2))
    }

    private func send(_ part: StrokePart) {
        guard canDraw else { return }
        session.canvas.parts.append(part)
        server.sendStroke(chatId: chatId, gameId: gameId, part: part)
    }

    func undo() { erase(session.canvas.lastStroke) }

    func clear() {
        erase(session.canvas.parts)
        // There is nothing left to erase.
        if session.canvas.parts.isEmpty { session.isErasing = false }
    }

    private func erase(_ parts: [StrokePart]) {
        guard canDraw, pen == nil, !parts.isEmpty else { return }
        let ids = Set(parts.map(\.id))
        session.canvas.parts.removeAll { ids.contains($0.id) }
        session.canvas.isOwn = true
        server.eraseStrokes(chatId: chatId, gameId: gameId, parts: parts)
    }

    // MARK: Guessing

    func type(_ text: String) {
        let text = String(text.prefix(QuickDraw.maxGuessLength))
        guard text != session.typed else { return }
        session.typed = text
        session.missed = nil
        shareDraft()
    }

    /// The text field is free for the next guess at once; every second counts.
    func guess() {
        let guess = QuickDraw.tidy(session.typed)
        guard let live, live.phase == .drawing, live.drawerId != uid, session.isJoined, !guess.isEmpty else { return }
        let round = live.round
        session.typed = ""
        session.missed = nil
        Task {
            let reply = await ask(.guess(round: round, text: guess))
            guard self.live?.round == round, self.live?.phase == .drawing else { return }
            if reply == nil {
                // Didn't get there: it can be sent again, unless there is a newer one.
                if session.typed.isEmpty { session.typed = guess }
            } else if reply?.correct == false {
                session.missed = guess
                session.misses += 1
            }
            // Until now, so the person who draws sees it turn into a guess. A right one goes with the round.
            if reply?.correct != true { shareDraft() }
        }
    }

    // MARK: Showing the drawer what is typed

    private func keepSharingDraft(_ live: DrawLive) {
        let round = live.phase == .drawing && live.drawerId != uid ? live.round : nil
        guard round != draftRound else { return }
        stopSharingDraft()
        draftRound = round
        // Something may still be in the box after a while away.
        shareDraft()
    }

    /// The first letter goes out at once, and then the latest text now and then while it changes.
    private func shareDraft() {
        guard draftRound != nil else { return }
        draft = QuickDraw.tidy(session.typed)
        if draftTimer == nil { sendDraft() }
    }

    private func sendDraft() {
        guard let draftRound, draft != sentDraft, draft.isEmpty || session.secondsLeft > 0 else { return }
        server.setDraft(chatId: chatId, gameId: gameId, uid: uid, round: draftRound, text: draft.isEmpty ? nil : draft)
        sentDraft = draft
        draftTimer = Task {
            await pause(timing.draft)
            if Task.isCancelled { return }
            draftTimer = nil
            sendDraft()
        }
    }

    /// The round is over, or the game went off the screen.
    private func stopSharingDraft() {
        draftTimer?.cancel()
        draftTimer = nil
        if let draftRound, !sentDraft.isEmpty {
            server.setDraft(chatId: chatId, gameId: gameId, uid: uid, round: draftRound, text: nil)
        }
        draftRound = nil
        draft = ""
        sentDraft = ""
    }

    private func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }
}

// MARK: - What it says

/// The same words as on Android; see `QuickDrawContent.kt`.
enum QuickDrawText {
    /// Everyone who was there for a round, most points first.
    static func scores(
        playedIds: [String], scores: [String: Int], gained: [String: Int] = [:], name: (String) -> String?
    ) -> [PlayerScore] {
        let winners = QuickDraw.winners(playedIds: playedIds, scores: scores)
        return playedIds.enumerated()
            .map { (index: $0, uid: $1, score: scores[$1, default: 0], gained: gained[$1, default: 0]) }
            .sorted { ($1.score, $0.index) < ($0.score, $1.index) }
            .map {
                PlayerScore(
                    id: $0.uid, name: TriviaText.shownName(name($0.uid)), score: $0.score,
                    isWinner: winners.contains($0.uid), text: GemBlitzText.number($0.score),
                    spoken: GemBlitzText.points($0.score) + ($0.gained > 0 ? ", \($0.gained) more" : ""),
                    detail: $0.gained > 0 ? "+\($0.gained)" : nil
                )
            }
    }

    /// "Logan won Doodle Guess with 340 points", as in the notification; see `drawResultText` in `quickDraw.ts`.
    static func result(_ scores: [PlayerScore]) -> String {
        guard !scores.isEmpty else { return TriviaText.nobodyPlayed }
        let winners = scores.filter(\.isWinner)
        guard let first = winners.first else { return "Doodle Guess ended without a winner" }
        let names = together(winners.map(\.name))
        return "\(names) \(winners.count == 1 ? "won" : "tied at") Doodle Guess with \(first.score) points"
    }

    /// In the thread. Without who is drawing: nobody may have it open any more.
    static func card(_ game: TriviaGame, live: DrawLive, uid: String, name: (String) -> String?) -> GameCardState {
        if game.isFinished {
            let scores = scores(playedIds: game.playedIds, scores: live.scores, name: name)
            return GameCardState(status: result(scores), scores: scores, action: GameCardState.seeResults)
        }
        let hasPlace = game.hasPlace(for: uid)
        let status = live.round == 0 ? "Draw and guess together, live" : round(live)
        return GameCardState(status: hasPlace ? status : "\(status). This game is full.", action: hasPlace ? "Join" : nil)
    }

    static func round(_ live: DrawLive) -> String { "Round \(live.round) of \(live.rounds)" }

    /// "_ _ _   _ _ _" for "hot dog".
    static func blanks(_ lengths: [Int]) -> String {
        lengths.map { Array(repeating: "_", count: $0).joined(separator: " ") }.joined(separator: "   ")
    }

    /// For VoiceOver: "2 words: 3 and 3 letters".
    static func spokenBlanks(_ lengths: [Int]) -> String {
        lengths.count == 1 ? "\(lengths[0]) letters" : "\(lengths.count) words: \(together(lengths.map(String.init))) letters"
    }

    private static func together(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return "\(names.dropLast().joined(separator: ", ")) and \(last)"
    }
}

/// Someone's guess, large enough for the person who draws to read at a glance.
struct GuessPill: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable { case typing, wrong, right }

    /// The same while someone types and then sends that, so one turns into the other.
    var id: String
    var name: String
    var text: String
    var state: State

    var spoken: String {
        switch state {
        case .typing: return "\(name) is typing: \(text)"
        case .wrong: return "\(name) guessed: \(text)"
        case .right: return "\(name) guessed it: \(text)"
        }
    }

    /// Older guesses would only be in the way.
    private static let shownGuesses = 6

    /// Who guessed it, then what is being typed, then the wrong guesses with the latest first. The same as on Android.
    static func all(
        _ live: DrawLive, guesses: [WrongGuess], drafts: [GuessDraft], playerIds: [String], name: (String) -> String
    ) -> [GuessPill] {
        let latest = Dictionary(guesses.map { ($0.uid, $0) }) { $1 }
        let isDrawing = live.phase == .drawing
        func place(_ draft: GuessDraft) -> Int { playerIds.firstIndex(of: draft.uid) ?? playerIds.count }
        // A guess that was judged is there a moment before its draft is gone.
        let typing = drafts.filter { isDrawing && $0.text != latest[$0.uid]?.text }.sorted { place($0) < place($1) }
        let right = isDrawing ? nil : live.winnerId
        let busy = Set(typing.map(\.uid) + [right].compactMap { $0 })
        return [right].compactMap { $0 }.map { GuessPill(id: $0, name: name($0), text: live.word ?? "", state: .right) }
            + typing.map { GuessPill(id: $0.uid, name: name($0.uid), text: $0.text, state: .typing) }
            + guesses.suffix(shownGuesses).reversed().map {
                let isLatest = $0.id == latest[$0.uid]?.id && !busy.contains($0.uid)
                return GuessPill(id: isLatest ? $0.uid : "guess \($0.id)", name: name($0.uid), text: $0.text, state: .wrong)
            }
    }
}

/// What the screen of a game of Quick Draw shows, as plain values.
enum QuickDrawContent: Equatable, Sendable {
    /// In the lobby, or for a second person to come back.
    struct Waiting: Equatable, Sendable {
        /// Nil before the first round.
        var round: String?
        var scores: [PlayerScore]
        var problem: String?
        /// Everyone in the lobby. Empty after the first round.
        var people: [LobbyPerson] = []
        /// What the lobby waits for. Nil when nobody is the host, so the game begins with a second person.
        var hint: String?
        var isHost = false
        var canStart = false
        var isStarting = false
    }

    enum Role: Equatable, Sendable { case drawer, guesser, reveal }

    struct Round: Equatable, Sendable {
        var number: Int
        var round: String
        /// What to draw, who draws, or how the round ended.
        var title: String
        /// Below it: the blanks, or who guessed the word.
        var detail: String?
        var spokenDetail: String?
        var role: Role
        var secondsLeft: Int
        /// Everything on the canvas but the line under the finger.
        var parts: [StrokePart]
        /// Nil while erasing.
        var color: DrawColor?
        /// There is something to undo or clear.
        var canErase: Bool
        /// "Ann: sausage", the latest last.
        var guesses: [String]
        /// The same for whoever drew this round, with what is being typed. Nil for everyone else, who must not see that.
        var pills: [GuessPill]?
        var typed: String
        var message: String?
        var misses: Int
        var problem: String?
        var scores: [PlayerScore]
        /// In the reveal: this person guessed the word, or someone guessed what they drew.
        var didWell: Bool
    }

    case loading
    case message(String)
    case waiting(Waiting)
    case round(Round)
    case ended(status: String, scores: [PlayerScore])

    /// More wouldn't fit below the canvas.
    static let shownGuesses = 3

    init(session: QuickDrawSession, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if session.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
        } else if let refusal = session.refusal {
            self = .message(refusal)
        } else if let game = followed?.game, let live = game.live {
            if game.isFinished {
                let scores = QuickDrawText.scores(playedIds: game.playedIds, scores: live.scores, name: name)
                self = .ended(status: QuickDrawText.result(scores), scores: scores)
            } else if !session.isJoined {
                self = session.problem.map(Self.message) ?? .loading
            } else if live.phase == .waiting {
                self = .waiting(Self.waiting(session, game, live, uid: uid, name: name))
            } else {
                self = .round(Self.round(session, game, live, uid: uid, name: name))
            }
        } else {
            self = followed?.isUnavailable == true ? .message("This game can't be opened right now.") : .loading
        }
    }

    private static func waiting(
        _ session: QuickDrawSession, _ game: TriviaGame, _ live: DrawLive, uid: String, name: (String) -> String?
    ) -> Waiting {
        let here = live.lobby?.here ?? []
        let host = live.lobby?.host
        return Waiting(
            round: live.round > 0 ? QuickDrawText.round(live) : nil,
            scores: running(game, live, name),
            problem: session.problem,
            people: GameLobby.people(here, uid: uid, name: name),
            hint: host.map { GameLobby.hint(host: $0, uid: uid, count: here.count, name: name) },
            isHost: host == uid,
            canStart: host == uid && here.count >= GameLobby.minPlayers && !session.isStarting,
            isStarting: session.isStarting
        )
    }

    /// Nobody has won yet.
    private static func running(_ game: TriviaGame, _ live: DrawLive, _ name: (String) -> String?) -> [PlayerScore] {
        QuickDrawText.scores(playedIds: game.playedIds, scores: live.scores, gained: live.points, name: name).map {
            var score = $0
            score.isWinner = false
            return score
        }
    }

    private static func round(
        _ session: QuickDrawSession, _ game: TriviaGame, _ live: DrawLive, uid: String, name: (String) -> String?
    ) -> Round {
        func shown(_ person: String?) -> String { TriviaText.shownName(person.flatMap(name)) }
        let role: Role = live.phase == .reveal ? .reveal : live.drawerId == uid ? .drawer : .guesser
        let title: String
        var detail: String?
        switch role {
        case .reveal:
            title = "It was “\(live.word ?? "")”"
            switch live.winnerId {
            case nil: detail = "Nobody guessed it"
            case uid: detail = "You guessed it!"
            default: detail = "\(shown(live.winnerId)) guessed it"
            }
        case .drawer:
            let word = session.word.flatMap { $0.round == live.round ? $0.text : nil }
            title = word.map { "Draw “\($0)”" } ?? "Your turn to draw!"
        case .guesser:
            title = "\(shown(live.drawerId)) is drawing"
            detail = QuickDrawText.blanks(live.lengths)
        }
        // What the last round left there goes away a moment after the new one begins.
        let isCurrent = session.canvas.round == live.round
        let parts = isCurrent ? session.canvas.parts : []
        return Round(
            number: live.round,
            round: QuickDrawText.round(live),
            title: title,
            detail: detail,
            spokenDetail: role == .guesser ? QuickDrawText.spokenBlanks(live.lengths) : nil,
            role: role,
            secondsLeft: session.secondsLeft,
            parts: parts,
            color: session.isErasing ? nil : session.color,
            canErase: !parts.isEmpty,
            guesses: isCurrent ? session.guesses.suffix(shownGuesses).map {
                "\($0.uid == uid ? "You" : shown($0.uid)): \($0.text)"
            } : [],
            pills: live.drawerId == uid ? GuessPill.all(
                live, guesses: isCurrent ? session.guesses : [], drafts: isCurrent ? session.drafts : [],
                playerIds: game.playerIds, name: shown
            ) : nil,
            typed: session.typed,
            message: session.missed.map { "“\($0)” isn't it" },
            misses: session.misses,
            problem: session.problem,
            scores: running(game, live, name),
            didWell: role == .reveal && live.points[uid, default: 0] > 0
        )
    }
}
