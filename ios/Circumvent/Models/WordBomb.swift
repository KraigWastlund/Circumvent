import Foundation
import Observation

/// The rules of Word Bomb: a bomb goes around, and whoever has it needs a word with the given
/// letters before the fuse burns down. The server plays it (`firebase/functions/src/wordBomb.ts`);
/// the app shows how it stands and says what its person does.
enum WordBomb {
    static let title = "Word Fuse"
    static let lives = 3
    /// The server refuses anything longer.
    static let maxWordLength = 40
    /// The bomb trembles and ticks higher with less of the fuse left than this.
    static let hurryShare = 0.35
}

// MARK: - What the server sends

/// The last thing that happened to the bomb.
enum BombEvent: Equatable, Sendable {
    case found(uid: String, word: String)
    case boom(uid: String, combo: String)

    var uid: String {
        switch self {
        case .found(let uid, _), .boom(let uid, _): return uid
        }
    }

    var isBoom: Bool {
        if case .boom = self { true } else { false }
    }
}

/// Whose turn it is. Times are in milliseconds on the server's clock.
struct BombTurn: Equatable, Sendable {
    var uid: String
    /// In lowercase.
    var combo: String
    var startsAt: Int
    var endsAt: Int
}

/// `bomb` in the document of a game of Word Bomb.
struct BombState: Equatable, Sendable {
    /// 0 before the first round.
    var round = 0
    /// Who has the game open and is in the next round.
    var circle: [String] = []
    /// Everyone in this round, or in the last one, in the order the bomb goes around.
    var players: [String] = []
    /// 0 is out.
    var lives: [String: Int] = [:]
    /// Goes up with everything that happens to the bomb.
    var turn = 0
    /// Nil before the first round and between rounds.
    var current: BombTurn?
    var usedWords: [String] = []
    var last: BombEvent?
    /// Of the last round.
    var winner: String?
    /// How many rounds everyone has won.
    var wins: [String: Int] = [:]
    /// Who starts the first round. Nil after that, and when anyone may.
    var host: String?

    func isAlive(_ uid: String) -> Bool { lives[uid, default: 0] > 0 }

    /// What this device can tell about a word without the server, which has the dictionary.
    func problem(with word: String) -> BombProblem? {
        guard let current else { return .tooLate }
        if !word.contains(current.combo) { return .missesCombo }
        return usedWords.contains(word) ? .usedWord : nil
    }
}

extension BombState {
    init?(data: Any?) {
        guard let data = data as? [String: Any],
              let round = data["round"] as? Int, let turn = data["turn"] as? Int,
              let circle = data["circle"] as? [String], let players = data["players"] as? [String],
              let lives = data["lives"] as? [String: Int], let wins = data["wins"] as? [String: Int],
              let usedWords = data["usedWords"] as? [String] else { return nil }
        var current: BombTurn?
        if data["phase"] as? String == "round" {
            guard let uid = data["turnUid"] as? String, let combo = data["combo"] as? String,
                  let startsAt = data["startsAt"] as? Int, let endsAt = data["endsAt"] as? Int else { return nil }
            current = BombTurn(uid: uid, combo: combo, startsAt: startsAt, endsAt: endsAt)
        }
        self.init(
            round: round, circle: circle, players: players, lives: lives, turn: turn, current: current,
            usedWords: usedWords, last: BombEvent(data: data["last"]), winner: data["winner"] as? String, wins: wins,
            host: data["host"] as? String
        )
    }
}

extension BombEvent {
    init?(data: Any?) {
        guard let data = data as? [String: Any], let uid = data["uid"] as? String else { return nil }
        if data["kind"] as? String == "word", let word = data["word"] as? String {
            self = .found(uid: uid, word: word)
        } else if data["kind"] as? String == "boom", let combo = data["combo"] as? String {
            self = .boom(uid: uid, combo: combo)
        } else {
            return nil
        }
    }
}

/// Why a word wasn't taken. The names are what the server sends.
enum BombProblem: String, CaseIterable, Sendable {
    case missesCombo, usedWord, notAWord, tooLate
}

/// What the app tells `playWordBomb`.
enum BombAction: Equatable, Sendable {
    /// Has the game open, so is in from the next round on. Said again while waiting for the host.
    case join
    case leave
    case start
    case word(turn: Int, word: String)
    /// The fuse of this turn has burned down.
    case boom(turn: Int)
}

struct BombReply: Decodable, Equatable, Sendable {
    /// The server's clock, in milliseconds.
    var now: Int
    var problem: BombProblem?

    private enum CodingKeys: String, CodingKey { case now, problem }

    init(now: Int, problem: BombProblem? = nil) {
        self.now = now
        self.problem = problem
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        now = try container.decode(Int.self, forKey: .now)
        // One this version doesn't know is still a problem with the word.
        problem = try container.decodeIfPresent(String.self, forKey: .problem).map { BombProblem(rawValue: $0) ?? .notAWord }
    }
}

/// The server's clock, which fuses go by, so they are right on a device whose own clock is off.
/// Everything is in milliseconds.
struct ServerClock {
    /// Goes on evenly, also while the device sleeps.
    private let clock: () -> Int
    private var ahead: Int
    private var delay = Int.max

    /// - Parameter guess: What the device thinks the time is, until the server has said something.
    init(clock: @escaping () -> Int, guess: Int) {
        self.clock = clock
        ahead = guess - clock()
    }

    var now: Int { clock() + ahead }

    /// The server's time came with a reply. The faster the reply, the better it tells the time.
    mutating func learn(_ serverNow: Int, askedAt: Int) {
        let took = clock() - askedAt
        guard took <= delay else { return }
        delay = took
        ahead = serverNow + took / 2 - clock()
    }

    private static let origin = ContinuousClock.now

    static func uptime() -> Int { milliseconds(origin.duration(to: .now)) }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds) * 1_000 + Int(duration.components.attoseconds / 1_000_000_000_000_000)
    }
}

// MARK: - Playing

/// What only this device knows about a game of Word Bomb. Everything else is in the game.
struct WordBombSession: Equatable, Sendable {
    /// What is in the text field.
    var typed = ""
    var isSending = false
    var isStarting = false
    /// Why the last word wasn't taken, or something else didn't work.
    var problem: String?
    /// How often a word wasn't taken; each time shakes the text field.
    var refusals = 0
    var isDeleted = false

    mutating func refused(_ why: String) {
        isSending = false
        problem = why
        refusals += 1
    }
}

/// `GameRepository` in the app.
protocol WordBombPlaying: Sendable {
    /// What comes of it is in the game. Throws a `GameFailure`.
    func playWordBomb(chatId: String, gameId: String, action: BombAction) async throws -> BombReply
}

/// Tells the server what this person does in a game of Word Bomb. While the screen shows, they are
/// in the circle, and this device is one of those that say when a fuse has burned down.
@MainActor
@Observable
final class WordBombPlay {
    /// In milliseconds.
    struct Timing: Sendable {
        /// How long after a fuse the bomb goes off, so a word that is on its way still counts.
        /// `GRACE_MS` in `wordBomb.ts`.
        var grace = 1_000
        /// Between one device and the next saying so, so mostly one asks.
        var nextDevice = 300
        var retry = 1_500
        /// How often the app says someone is in the lobby; the server forgets them after 40 seconds.
        var seen = 15_000
        /// A reply this slow tells the time badly.
        var slow = 600
    }

    let chatId: String
    let gameId: String
    let uid: String
    private(set) var session = WordBombSession()
    @ObservationIgnored private let server: WordBombPlaying
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let clock: () -> Int
    @ObservationIgnored private var serverClock: ServerClock
    @ObservationIgnored private var cancelCard: (() -> Void)?
    /// Nil also once the game has ended.
    @ObservationIgnored private var bomb: BombState?
    @ObservationIgnored private var isHere = false
    @ObservationIgnored private var mustLeave = false
    /// The turn this device last got a place in. The game says so a moment later.
    @ObservationIgnored private var joinedAt: Int?
    /// There is no place, so asking again is no use.
    @ObservationIgnored private var isOnlyWatching = false
    /// Joining and leaving, one after the other, so they reach the server in order.
    @ObservationIgnored private(set) var presence: Task<Void, Never>?
    /// Until the first round.
    @ObservationIgnored private var lobby: Task<Void, Never>?
    /// The server hasn't heard from this device in a while.
    @ObservationIgnored private var mustBeSeen = false
    @ObservationIgnored private var fuse: (turn: Int, endsAt: Int, task: Task<Void, Never>)?

    init(
        chatId: String, gameId: String, uid: String, server: WordBombPlaying, timing: Timing = Timing(),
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

    /// The server's time, which fuses go by.
    var now: Int { serverClock.now }

    /// As in `GamePlay`: the thread stops listening while another chat is on top of it.
    func followCard(_ listen: (@escaping (Message?) -> Void) -> () -> Void) {
        guard cancelCard == nil else { return }
        cancelCard = listen { [weak self] card in
            guard card?.isDeleted == true else { return }
            MainActor.assumeIsolated { self?.session.isDeleted = true }
        }
    }

    func stopFollowingCard() {
        cancelCard?()
        cancelCard = nil
    }

    /// The game's document says something new.
    func changed(_ game: TriviaGame?) {
        let next = game?.isFinished == false ? game?.bomb : nil
        if next?.turn != bomb?.turn {
            session.typed = ""
            session.isSending = false
            session.isStarting = false
            session.problem = nil
        }
        bomb = next
        settlePresence()
        watchLobby()
        watchFuse()
    }

    /// The screen shows, or no longer does.
    func setHere(_ here: Bool) {
        guard isHere != here else { return }
        isHere = here
        mustLeave = !here
        if here { isOnlyWatching = false }
        settlePresence()
        watchLobby()
        watchFuse()
    }

    // MARK: Being in the circle

    /// Also when the server took this person out for not finding any word.
    private var isMissing: Bool {
        guard let bomb, !isOnlyWatching, !session.isDeleted else { return false }
        return !bomb.circle.contains(uid) && bomb.turn != joinedAt
    }

    private func settlePresence() {
        // One that is running looks again before it ends.
        guard presence == nil, isHere ? isMissing || mustBeSeen : mustLeave else { return }
        presence = Task {
            while true {
                if isHere, isMissing {
                    mustBeSeen = false
                    await join()
                } else if isHere, mustBeSeen {
                    mustBeSeen = false
                    await quietly(.join)
                } else if !isHere, mustLeave {
                    mustLeave = false
                    await quietly(.leave)
                    joinedAt = nil
                } else {
                    break
                }
            }
            presence = nil
        }
    }

    /// Nobody should wait for a host who is gone, so the server wants to hear who is still there.
    private func watchLobby() {
        guard isHere, bomb?.round == 0 else {
            lobby?.cancel()
            lobby = nil
            mustBeSeen = false
            return
        }
        guard lobby == nil else { return }
        lobby = Task {
            while true {
                await pause(timing.seen)
                if Task.isCancelled { return }
                guard !isOnlyWatching, !session.isDeleted else { continue }
                mustBeSeen = true
                settlePresence()
            }
        }
    }

    private func join() async {
        let turn = bomb?.turn
        let askedAt = clock()
        do {
            _ = try await ask(.join)
            joinedAt = turn
            session.problem = nil
            // The next reply is faster.
            if clock() - askedAt > timing.slow { await quietly(.join) }
        } catch {
            let failure = Self.failure(error)
            show(failure)
            switch failure {
            case .offline, .unknown: await pause(timing.retry)
            default: isOnlyWatching = true
            }
        }
    }

    // MARK: The fuse

    /// Waits for the fuse and says that it has burned down, until the game says what came of it.
    private func watchFuse() {
        let current = isHere ? bomb?.current : nil
        if let fuse, let bomb, let current, fuse.turn == bomb.turn, fuse.endsAt == current.endsAt { return }
        fuse?.task.cancel()
        fuse = nil
        guard let bomb, let current else { return }
        // Whoever has the bomb first, then one device after the other.
        let place = current.uid == uid ? 0 : (bomb.circle.firstIndex(of: uid) ?? -1) + 1
        let turn = bomb.turn
        let endsAt = current.endsAt
        fuse = (turn, endsAt, Task {
            while !Task.isCancelled {
                await pause(max(endsAt + timing.grace - now, 0) + place * timing.nextDevice)
                if Task.isCancelled { return }
                await quietly(.boom(turn: turn))
                await pause(timing.retry)
            }
        })
    }

    // MARK: What the person does

    func type(_ text: String) {
        let text = String(text.prefix(WordBomb.maxWordLength))
        guard text != session.typed else { return }
        session.typed = text
        session.problem = nil
    }

    func start() {
        guard !session.isStarting, let bomb, bomb.current == nil else { return }
        session.isStarting = true
        session.problem = nil
        Task {
            do { _ = try await ask(.start) } catch { show(Self.failure(error)) }
            session.isStarting = false
        }
    }

    func send() {
        let word = session.typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let bomb, let current = bomb.current, current.uid == uid, !session.isSending, !word.isEmpty else { return }
        if let problem = bomb.problem(with: word) {
            session.refused(WordBombText.problem(problem, word: word, combo: current.combo))
            return
        }
        session.isSending = true
        session.problem = nil
        let turn = bomb.turn
        Task {
            var failure: GameFailure?
            var problem: BombProblem?
            do { problem = try await ask(.word(turn: turn, word: word)).problem } catch { failure = Self.failure(error) }
            if failure == .refused(.deleted) { session.isDeleted = true }
            // Otherwise the bomb has moved on, which says more than this.
            guard self.bomb?.turn == turn else { return }
            if let failure {
                session.isSending = false
                show(failure)
            } else if let problem {
                session.refused(WordBombText.problem(problem, word: word, combo: current.combo))
            }
        }
    }

    // MARK: Asking

    private func ask(_ action: BombAction) async throws -> BombReply {
        let askedAt = clock()
        let reply = try await server.playWordBomb(chatId: chatId, gameId: gameId, action: action)
        let guess = now
        serverClock.learn(reply.now, askedAt: askedAt)
        if abs(now - guess) > 500 {
            // The wait for the fuse went by the wrong time.
            fuse?.task.cancel()
            fuse = nil
            watchFuse()
        }
        return reply
    }

    /// For what is tried again, or doesn't matter to this person.
    private func quietly(_ action: BombAction) async {
        do {
            _ = try await ask(action)
        } catch {
            if Self.failure(error) == .refused(.deleted) { session.isDeleted = true }
        }
    }

    private func show(_ failure: GameFailure) {
        switch failure {
        case .refused(.deleted): session.isDeleted = true
        // The game says so itself.
        case .refused(.ended): break
        default: session.problem = failure.message
        }
    }

    private func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private static func failure(_ error: Error) -> GameFailure { error as? GameFailure ?? .unknown }
}

// MARK: - What it says

/// The same words as on Android; see `WordBombContent.kt`.
enum WordBombText {
    static func rounds(_ count: Int) -> String { count == 1 ? "1 round" : "\(count) rounds" }

    static func lives(_ count: Int) -> String {
        switch count {
        case 0: return "out"
        case 1: return "1 life left"
        default: return "\(count) lives left"
        }
    }

    static func problem(_ problem: BombProblem, word: String, combo: String) -> String {
        switch problem {
        case .missesCombo: return "\(word.uppercased()) doesn't have \(combo.uppercased()) in it"
        case .usedWord: return "\(word.uppercased()) was already used this round"
        case .notAWord: return "\(word.uppercased()) isn't in the word list"
        case .tooLate: return "Too late!"
        }
    }

    /// What just happened, for everyone.
    static func event(_ event: BombEvent, lives: Int, uid: String, name: (String) -> String?) -> String {
        let who = person(event.uid, uid: uid, name: name)
        switch event {
        case .found(_, let word): return "\(who): \(word.uppercased())"
        case .boom where lives > 0: return "Boom! \(who) lost a life"
        case .boom: return event.uid == uid ? "Boom! You're out" : "Boom! \(who) is out"
        }
    }

    static func person(_ other: String, uid: String, name: (String) -> String?) -> String {
        other == uid ? "You" : TriviaText.shownName(name(other))
    }

    /// Everyone who has played, most rounds first.
    static func scores(playedIds: [String], wins: [String: Int], name: (String) -> String?) -> [PlayerScore] {
        let most = playedIds.map { wins[$0, default: 0] }.max() ?? 0
        return playedIds.enumerated()
            .map { (index: $0, uid: $1, won: wins[$1, default: 0]) }
            .sorted { ($1.won, $0.index) < ($0.won, $1.index) }
            .map {
                PlayerScore(
                    id: $0.uid, name: TriviaText.shownName(name($0.uid)), score: $0.won,
                    isWinner: $0.won > 0 && $0.won == most, text: "\($0.won)", spoken: "\(rounds($0.won)) won"
                )
            }
    }

    /// "Logan won Word Fuse with 2 rounds".
    static func result(_ scores: [PlayerScore]) -> String {
        let winners = scores.filter(\.isWinner)
        guard let first = winners.first, let last = winners.last else {
            // Such as when everyone closed the game in the middle of the first round.
            return scores.isEmpty ? TriviaText.nobodyPlayed : "Nobody won a round"
        }
        guard winners.count > 1 else { return "\(first.name) won Word Fuse with \(rounds(first.score))" }
        let others = winners.dropLast().map(\.name).joined(separator: ", ")
        return "\(others) and \(last.name) tied at Word Fuse with \(rounds(first.score))"
    }

    /// How a round ended.
    static func roundWinner(_ bomb: BombState, uid: String, name: (String) -> String?) -> String? {
        guard bomb.round > 0 else { return nil }
        guard let winner = bomb.winner else { return "Round \(bomb.round) is over" }
        return winner == uid
            ? "You won round \(bomb.round)!"
            : "\(TriviaText.shownName(name(winner))) won round \(bomb.round)"
    }

    /// The card shows the game live, so it's worth opening while others play.
    static func card(_ game: TriviaGame, bomb: BombState, uid: String, name: (String) -> String?) -> GameCardState {
        if game.isFinished {
            let scores = scores(playedIds: game.playedIds, wins: bomb.wins, name: name)
            return GameCardState(status: result(scores), scores: scores, action: GameCardState.seeResults)
        }
        let status: String
        if let current = bomb.current {
            let holder = current.uid == uid ? "You have" : "\(TriviaText.shownName(name(current.uid))) has"
            status = "Round \(bomb.round): \(holder) the bomb with \(current.combo.uppercased())"
        } else {
            let winner = roundWinner(bomb, uid: uid, name: name)
            if bomb.circle.isEmpty {
                status = winner ?? "Nobody is waiting to play yet"
            } else {
                let ready = bomb.circle.count == 1 ? "1 person is ready to play" : "\(bomb.circle.count) people are ready to play"
                // "You won round 2!" ends in its own mark.
                status = winner.map { $0.hasSuffix("!") ? "\($0) \(ready)" : "\($0). \(ready)" } ?? ready
            }
        }
        let onlyWatches = !game.hasPlace(for: uid) || (bomb.current != nil && !bomb.isAlive(uid))
        return GameCardState(status: status, action: onlyWatches ? "Watch" : "Join")
    }
}

/// Someone in the circle around the bomb.
struct BombPlayer: Identifiable, Equatable, Sendable {
    /// The player's uid.
    var id: String
    var name: String
    /// Nil between rounds.
    var lives: Int?
    var hasBomb = false

    var spoken: String {
        [name, lives.map(WordBombText.lives), hasBomb ? "has the bomb" : nil].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The bomb went off, or else someone found a word or a round began.
struct BombMoment: Equatable, Sendable {
    var turn: Int
    var isBoom: Bool
}

/// What the screen of a game of Word Bomb shows, as plain values.
enum WordBombContent: Equatable, Sendable {
    /// How this person takes part.
    enum Role: Equatable, Sendable { case hasBomb, playing, watching }

    /// Before the first round and between rounds.
    struct Waiting: Equatable, Sendable {
        /// Who won the last round; nil before the first one.
        var headline: String?
        /// Who is in the next round.
        var players: [LobbyPerson]
        var scores: [PlayerScore]
        /// "Play" or "Start Round 2". Nil for those who wait for the host.
        var action: String?
        var canStart: Bool
        /// What everyone waits for.
        var hint: String?
        var isStarting: Bool
        var problem: String?
        var isFirst: Bool
        var moment: BombMoment
    }

    struct Round: Equatable, Sendable {
        var number: Int
        var moment: BombMoment
        var turn: BombTurn
        var players: [BombPlayer]
        /// "Your turn!", or who has the bomb.
        var headline: String
        /// The last word or bang.
        var event: String?
        var last: BombEvent?
        var role: Role
        var typed: String
        var isSending: Bool
        var problem: String?
        var refusals: Int
        /// For those who only watch.
        var hint: String?
    }

    case loading
    case message(String)
    case waiting(Waiting)
    case round(Round)
    case ended(status: String, scores: [PlayerScore])

    var moment: BombMoment? {
        switch self {
        case .waiting(let waiting): return waiting.moment
        case .round(let round): return round.moment
        case .loading, .message, .ended: return nil
        }
    }

    init(session: WordBombSession, followed: FollowedGame?, uid: String, name: (String) -> String?) {
        if session.isDeleted {
            self = .message(GameFailure.refused(.deleted).message)
            return
        }
        guard let game = followed?.game, let bomb = game.bomb else {
            self = followed?.isUnavailable == true ? .message("This game can't be opened right now.") : .loading
            return
        }
        let scores = WordBombText.scores(playedIds: game.playedIds, wins: bomb.wins, name: name)
        let moment = BombMoment(turn: bomb.turn, isBoom: bomb.last?.isBoom == true)
        if game.isFinished {
            self = .ended(status: WordBombText.result(scores), scores: scores)
        } else if let turn = bomb.current {
            self = .round(Self.round(session, bomb, turn, moment, uid: uid, name: name))
        } else {
            let isEnough = bomb.circle.count >= GameLobby.minPlayers
            let mayStart = bomb.host == nil || bomb.host == uid
            self = .waiting(Waiting(
                headline: WordBombText.roundWinner(bomb, uid: uid, name: name),
                players: GameLobby.people(bomb.circle, uid: uid, name: name),
                scores: bomb.wins.isEmpty ? [] : scores,
                action: !mayStart ? nil : bomb.host == nil ? "Start Round \(bomb.round + 1)" : GameLobby.play,
                canStart: mayStart && bomb.circle.contains(uid) && isEnough && !session.isStarting,
                hint: bomb.host.map { GameLobby.hint(host: $0, uid: uid, count: bomb.circle.count, name: name) }
                    ?? (isEnough ? nil : GameLobby.needsPlayers),
                isStarting: session.isStarting,
                problem: session.problem,
                isFirst: bomb.round == 0,
                moment: moment
            ))
        }
    }

    private static func round(
        _ session: WordBombSession, _ bomb: BombState, _ turn: BombTurn, _ moment: BombMoment,
        uid: String, name: (String) -> String?
    ) -> Round {
        let role: Role = turn.uid == uid ? .hasBomb : bomb.isAlive(uid) ? .playing : .watching
        var hint: String?
        if role == .watching {
            if !bomb.circle.contains(uid) {
                hint = "You're watching this round."
            } else if bomb.players.contains(uid) {
                hint = "You're out. You're back in when the next round starts."
            } else {
                hint = "You're watching. You're in when the next round starts."
            }
        }
        return Round(
            number: bomb.round,
            moment: moment,
            turn: turn,
            players: bomb.players.map {
                BombPlayer(
                    id: $0, name: WordBombText.person($0, uid: uid, name: name),
                    lives: bomb.lives[$0, default: 0], hasBomb: $0 == turn.uid
                )
            },
            headline: role == .hasBomb ? "Your turn!" : "\(TriviaText.shownName(name(turn.uid))) has the bomb",
            event: bomb.last.map { WordBombText.event($0, lives: bomb.lives[$0.uid, default: 0], uid: uid, name: name) },
            last: bomb.last,
            role: role,
            typed: session.typed,
            isSending: session.isSending,
            problem: session.problem,
            refusals: session.refusals,
            hint: hint
        )
    }
}
