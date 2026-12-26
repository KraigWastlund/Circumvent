import Foundation
import Observation

/// A game's card in the thread: a text message with a `game` map, so app versions from before
/// games show the text. Only the server writes one; see `firebase/functions/src/games.ts`.
enum GameCard: Codable, Equatable, Hashable, Sendable {
    case trivia(gameId: String, level: TriviaLevel)
    case wordGuess(gameId: String)
    case gemBlitz(gameId: String)
    case wordHunt(gameId: String)
    case links(gameId: String)
    case sprint2048(gameId: String)
    case sudokuMini(gameId: String)
    case wordBomb(gameId: String)
    case quickDraw(gameId: String)
    /// Broken, or a kind or level of game this app version doesn't know: shows the message's text.
    case unsupported

    static let field = "game"
    static let triviaKind = "trivia"
    static let wordGuessKind = "wordGuess"
    static let gemBlitzKind = "gemBlitz"
    static let wordHuntKind = "wordHunt"
    static let linksKind = "links"
    static let sprint2048Kind = "sprint2048"
    static let sudokuMiniKind = "sudokuMini"
    static let wordBombKind = "wordBomb"
    static let quickDrawKind = "quickDraw"

    static func decode(_ value: Any?) -> GameCard? {
        guard let value else { return nil }
        guard let map = value as? [String: Any],
              let id = map["id"] as? String, MediaPaths.isValidObjectId(id) else { return .unsupported }
        switch map["kind"] as? String {
        case triviaKind:
            guard let level = (map["level"] as? String).flatMap(TriviaLevel.init) else { return .unsupported }
            return .trivia(gameId: id, level: level)
        case wordGuessKind:
            return .wordGuess(gameId: id)
        case gemBlitzKind:
            return .gemBlitz(gameId: id)
        case wordHuntKind:
            return .wordHunt(gameId: id)
        case linksKind:
            return .links(gameId: id)
        case sprint2048Kind:
            return .sprint2048(gameId: id)
        case sudokuMiniKind:
            return .sudokuMini(gameId: id)
        case wordBombKind:
            return .wordBomb(gameId: id)
        case quickDrawKind:
            return .quickDraw(gameId: id)
        default:
            return .unsupported
        }
    }
}

/// The sections of the game menu, in its order. The same as on Android.
enum GameCategory: CaseIterable, Sendable {
    /// Everyone plays at the same time.
    case live
    /// Each plays in their own time, within a day.
    case daily

    var title: String {
        switch self {
        case .live: return "Live"
        case .daily: return "Daily"
        }
    }

    /// Without enough questions there is no Trivia.
    func games(isTriviaReady: Bool) -> [GameMode] {
        GameMode.menu.filter { game in
            if case .trivia = game, !isTriviaReady { return false }
            return game.category == self
        }
    }
}

/// A game someone can start, as chosen in the + menu.
enum GameMode: Equatable, Hashable, Sendable {
    case trivia(TriviaLevel)
    case wordGuess
    case gemBlitz
    case wordHunt
    case links
    case sprint2048
    case sudokuMini
    case wordBomb
    case quickDraw

    /// Every game in the + menu, in its order within a category. Trivia is there once: its row opens the levels.
    static let menu: [GameMode] = [
        .trivia(.mixed), .wordGuess, .gemBlitz, .wordHunt, .links, .sprint2048, .sudokuMini,
        .wordBomb, .quickDraw,
    ]

    /// The section of the + menu that has it.
    var category: GameCategory {
        switch self {
        case .trivia, .wordGuess, .gemBlitz, .wordHunt, .links, .sprint2048, .sudokuMini: return .daily
        case .wordBomb, .quickDraw: return .live
        }
    }

    /// For the card and the game's screens.
    var title: String {
        switch self {
        case .trivia(let level): return level.title
        case .wordGuess: return WordGuess.title
        case .gemBlitz: return GemBlitz.title
        case .wordHunt: return WordHunt.title
        case .links: return Links.title
        case .sprint2048: return Sprint2048.title
        case .sudokuMini: return SudokuMini.title
        case .wordBomb: return WordBomb.title
        case .quickDraw: return QuickDraw.title
        }
    }

    /// Everywhere else, such as the chat list and the + menu: without a level.
    var previewText: String {
        switch self {
        case .trivia: return "Trivia"
        case .wordGuess: return WordGuess.title
        case .gemBlitz: return GemBlitz.title
        case .wordHunt: return WordHunt.title
        case .links: return Links.title
        case .sprint2048: return Sprint2048.title
        case .sudokuMini: return SudokuMini.title
        case .wordBomb: return WordBomb.title
        case .quickDraw: return QuickDraw.title
        }
    }

    var symbol: String {
        switch self {
        case .trivia: return "questionmark.bubble"
        case .wordGuess: return "w.square"
        case .gemBlitz: return "diamond"
        case .wordHunt: return "square.grid.4x3.fill"
        case .links: return "link"
        case .sprint2048: return "square.grid.2x2"
        case .sudokuMini: return "number.square"
        case .wordBomb: return "flame"
        case .quickDraw: return "scribble.variable"
        }
    }

    /// These cover the screen instead of being a sheet: swiping or drawing is part of them, or in
    /// Word Bomb, pulling the sheet away by accident would cost a life.
    var coversScreen: Bool {
        switch self {
        case .gemBlitz, .wordHunt, .sprint2048, .wordBomb, .quickDraw: return true
        case .trivia, .wordGuess, .links, .sudokuMini: return false
        }
    }

    /// Its results have Play Again. The others are played once a day. Keep the same as `REMATCH_KINDS` in `games.ts`.
    var canPlayAgain: Bool {
        switch self {
        case .trivia, .gemBlitz, .wordHunt, .sprint2048, .wordBomb, .quickDraw: return true
        case .wordGuess, .links, .sudokuMini: return false
        }
    }

    /// Someone who left goes on where they were, unlike in Trivia, which starts over.
    var canGoOn: Bool {
        switch self {
        case .trivia: return false
        case .wordGuess, .gemBlitz, .wordHunt, .links, .sprint2048, .sudokuMini, .wordBomb, .quickDraw: return true
        }
    }
}

/// A chat has one game each of every kind but Trivia, Word Bomb and Quick Draw a day. This is how today's stands for
/// someone who asked for a new one. The names are what the server sends.
enum TodaysGame: String, Sendable {
    /// They can still play it.
    case started
    /// They are done with it, or it has ended.
    case played

    /// - Parameter canPlayAgain: Play Again is right below, so nobody has to wait for tomorrow.
    func message(for title: String, canPlayAgain: Bool = false) -> String {
        switch self {
        case .started: return "Today's \(title) is already in this chat."
        case .played where canPlayAgain: return "Today's \(title) is already played."
        case .played: return "Today's \(title) is already played — come back tomorrow."
        }
    }
}

/// How hard a game is, chosen by whoever starts it. Keep the same as `LEVELS` in `games.ts`.
enum TriviaLevel: String, CaseIterable, Codable, Sendable {
    case easy, medium, hard, mixed

    var name: String { rawValue.capitalized }
    /// For the card and the game's screens. Everywhere else it's only `GameMode.previewText`.
    var title: String { "\(name) Trivia" }
}

// MARK: - What the server sends

/// `chats/{chatId}/games/{gameId}`: who has a place and who has played. The same for every kind of
/// game, except for the winners.
struct TriviaGame: Equatable, Sendable {
    /// Room for a whole chat. A game only fills up when people leave after joining and others
    /// take their place. Keep the same as `MAX_PLAYERS` in `games.ts`.
    static let maxPlayers = NewChatPeople.maxMembers
    static let questionCount = 10

    var isFinished = false
    var playerIds: [String] = []
    /// In the order they played.
    var playedIds: [String] = []
    /// Only in Word Bomb, which everyone plays at the same time.
    var bomb: BombState?
    /// Only in Quick Draw, which people play together too.
    var live: DrawLive?

    /// Whether this person has a place, or can still take one.
    func hasPlace(for uid: String) -> Bool {
        playerIds.contains(uid) || playerIds.count < Self.maxPlayers
    }

    /// Everyone with the most right answers, in the order they played. Not stored, so it stays
    /// right when someone deletes their account. Keep the same as `winnersOf` in `games.ts`.
    static func winners(playedIds: [String], scores: [String: Int]) -> [String] {
        let best = playedIds.compactMap { scores[$0] }.max()
        return best == nil ? [] : playedIds.filter { scores[$0] == best }
    }
}

extension TriviaGame {
    init?(data: [String: Any]) {
        guard let kind = data["kind"] as? String, 
              [
                  GameCard.triviaKind, GameCard.wordGuessKind, GameCard.gemBlitzKind, GameCard.wordHuntKind,
                  GameCard.linksKind, GameCard.sprint2048Kind, GameCard.sudokuMiniKind,
                  GameCard.wordBombKind, GameCard.quickDrawKind,
              ].contains(kind),
              let status = data["status"] as? String, ["open", "finished"].contains(status),
              let playerIds = data["playerIds"] as? [String],
              let playedIds = data["playedIds"] as? [String] else { return nil }
        var bomb: BombState?
        if kind == GameCard.wordBombKind {
            bomb = BombState(data: data["bomb"])
            if bomb == nil { return nil }
        }
        var live: DrawLive?
        if kind == GameCard.quickDrawKind {
            live = DrawLive(data: data["live"])
            if live == nil { return nil }
        }
        self.init(isFinished: status == "finished", playerIds: playerIds, playedIds: playedIds, bomb: bomb, live: live)
    }
}

/// `gameStatus/trivia`: how many questions of each difficulty are loaded. Written by
/// `publish-trivia.mjs`.
struct TriviaStatus: Equatable, Sendable {
    /// A game of any level can start, so the + menu offers Trivia.
    var isReady: Bool
}

extension TriviaStatus {
    init(data: [String: Any]) {
        isReady = ["easy", "medium", "hard"].allSatisfy { (data[$0] as? Int ?? 0) >= TriviaGame.questionCount }
    }
}

struct TriviaQuestion: Decodable, Equatable, Sendable {
    var text: String
    var choices: [String]
}

struct AnsweredTriviaQuestion: Decodable, Equatable, Sendable {
    var text: String
    var choices: [String]
    /// Position of the right choice.
    var answer: Int
}

/// `chats/{chatId}/games/{gameId}/results/current`, once this person may read it.
struct TriviaResults: Equatable, Sendable {
    var questions: [AnsweredTriviaQuestion]
    var scores: [String: Int]
}

extension TriviaResults {
    init?(data: [String: Any]) {
        guard let list = data["questions"] as? [[String: Any]], let scores = data["scores"] as? [String: Int] else { return nil }
        let questions = list.compactMap { question -> AnsweredTriviaQuestion? in
            guard let text = question["text"] as? String, let choices = question["choices"] as? [String],
                  let answer = question["answer"] as? Int, choices.indices.contains(answer) else { return nil }
            return AnsweredTriviaQuestion(text: text, choices: choices, answer: answer)
        }
        guard questions.count == list.count else { return nil }
        self.init(questions: questions, scores: scores)
    }
}

/// The results of any kind of game.
enum GameResults: Equatable, Sendable {
    case trivia(TriviaResults)
    case wordGuess(WordGuessResults)
    case gemBlitz(GemBlitzResults)
    case wordHunt(WordHuntResults)
    case links(LinksResults)
    case sprint2048(SprintResults)
    case sudokuMini(SudokuResults)

    init?(data: [String: Any]) {
        if let results = TriviaResults(data: data) {
            self = .trivia(results)
        } else if let results = WordGuessResults(data: data) {
            self = .wordGuess(results)
        } else if let results = SprintResults(data: data) {
            // Before Gem Blitz, whose results have a seed and scores as well.
            self = .sprint2048(results)
        } else if let results = GemBlitzResults(data: data) {
            self = .gemBlitz(results)
        } else if let results = WordHuntResults(data: data) {
            self = .wordHunt(results)
        } else if let results = LinksResults(data: data) {
            self = .links(results)
        } else if let results = SudokuResults(data: data) {
            self = .sudokuMini(results)
        } else {
            return nil
        }
    }

    var trivia: TriviaResults? {
        if case .trivia(let results) = self { results } else { nil }
    }

    var wordGuess: WordGuessResults? {
        if case .wordGuess(let results) = self { results } else { nil }
    }

    var gemBlitz: GemBlitzResults? {
        if case .gemBlitz(let results) = self { results } else { nil }
    }

    var wordHunt: WordHuntResults? {
        if case .wordHunt(let results) = self { results } else { nil }
    }

    var links: LinksResults? {
        if case .links(let results) = self { results } else { nil }
    }

    var sprint2048: SprintResults? {
        if case .sprint2048(let results) = self { results } else { nil }
    }

    var sudokuMini: SudokuResults? {
        if case .sudokuMini(let results) = self { results } else { nil }
    }
}

/// What someone gets for their answers. Asking again gives the same score and picks.
struct TriviaResult: Decodable, Equatable, Sendable {
    var score: Int
    var picks: [Int]
    var questions: [AnsweredTriviaQuestion]
    var scores: [String: Int]
    var finished: Bool
}

/// The reply to Play: the questions, or the first result for someone who has played.
enum GameEntry: Decodable, Equatable, Sendable {
    case questions([TriviaQuestion])
    case result(TriviaResult)

    private enum CodingKeys: String, CodingKey { case questions, result }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let result = try container.decodeIfPresent(TriviaResult.self, forKey: .result) {
            self = .result(result)
        } else {
            self = .questions(try container.decode([TriviaQuestion].self, forKey: .questions))
        }
    }
}

/// Why starting, joining or sending didn't work, with the text to show.
enum GameFailure: Error, Equatable, Sendable {
    /// Codes the server sends in the error's details.
    enum Reason: String, CaseIterable, Sendable {
        case full, ended, deleted, notReady, nobodyToPlay, unavailable, notJoined, notAWord, needsPlayers, notHost
    }

    case refused(Reason)
    case offline
    case signedOut
    case notAMember
    /// The server's own sentence.
    case server(String)
    case unknown

    var message: String {
        switch self {
        case .refused(.full): return "This game is full."
        case .refused(.ended): return "This game has ended."
        case .refused(.deleted): return "This game was deleted."
        case .refused(.notReady): return "Games aren't ready yet."
        case .refused(.nobodyToPlay): return "There's nobody else in this chat to play with."
        // Said the same way whoever blocked whom, so nobody is told they were blocked.
        case .refused(.unavailable): return "Games aren't available in this chat right now."
        case .refused(.notJoined): return "You don't have a place in this game any more. Close it and tap Play again."
        case .refused(.notAWord): return "That's not in the word list."
        case .refused(.needsPlayers): return "At least two people need to have the game open."
        case .refused(.notHost): return "Only the host can start the game."
        case .offline: return "Games need a connection. Check yours and try again."
        case .signedOut: return "Sign in again to continue."
        case .notAMember: return "You're no longer in this chat."
        case .server(let message): return message
        case .unknown: return "That didn't work. Try again."
        }
    }
}

extension GameFailure: LocalizedError {
    var errorDescription: String? { message }
}

// MARK: - Following games

/// What is known about one game right now.
struct FollowedGame: Equatable, Sendable {
    /// Nil while it loads.
    var game: TriviaGame?
    /// Nil until this person may read them.
    var results: GameResults?
    /// The game can't be read.
    var isUnavailable = false
    /// The game can be read, but its results can't.
    var areResultsUnavailable = false

    func hasPlayed(_ uid: String) -> Bool { game?.playedIds.contains(uid) == true }
    /// Word Bomb and Quick Draw don't need them: how they stand is in the game itself.
    func canReadResults(_ uid: String) -> Bool {
        game?.bomb == nil && game?.live == nil && (game?.isFinished == true || hasPlayed(uid))
    }
}

/// Where games come from. Each function starts listening and returns how to stop, and reports
/// nil when the document can't be read.
struct GameFeed {
    typealias Listen<Value> = (_ gameId: String, _ onChange: @escaping (Value?) -> Void) -> () -> Void

    var uid: String
    var listenToGame: Listen<TriviaGame>
    var listenToResults: Listen<GameResults>
    /// People in a game, whose names are needed.
    var onPeople: (Set<String>) -> Void = { _ in }
}

/// Keeps the games whose cards are on screen, and the open one, up to date. Use from the main
/// thread.
@Observable
final class GameFollower {
    /// Stays filled when a card leaves the screen, so it looks the same when it comes back.
    private(set) var games: [String: FollowedGame] = [:]
    @ObservationIgnored private var onScreen: Set<String> = []
    @ObservationIgnored private var openId: String?
    @ObservationIgnored private var gameCancels: [String: () -> Void] = [:]
    @ObservationIgnored private var resultsCancels: [String: () -> Void] = [:]

    func cardAppeared(_ id: String, feed: GameFeed) {
        onScreen.insert(id)
        follow(id, feed: feed)
    }

    func cardDisappeared(_ id: String) {
        onScreen.remove(id)
        stopIfUnused(id)
    }

    /// The game whose screen is open, or nil once it is closed.
    func setOpen(_ id: String?, feed: GameFeed) {
        let previous = openId
        openId = id
        if let id { follow(id, feed: feed) }
        if let previous { stopIfUnused(previous) }
    }

    private func follow(_ id: String, feed: GameFeed) {
        guard gameCancels[id] == nil else { return }
        gameCancels[id] = {}
        let cancel = feed.listenToGame(id) { [weak self] game in self?.changed(id, game: game, feed: feed) }
        // It can already have failed.
        if gameCancels[id] == nil { cancel() } else { gameCancels[id] = cancel }
    }

    private func changed(_ id: String, game: TriviaGame?, feed: GameFeed) {
        guard gameCancels[id] != nil else { return }
        guard let game else {
            // A refused listener never starts again by itself. The next time the card appears
            // or is opened makes a new one.
            stop(id)
            update(id) { $0 = FollowedGame(isUnavailable: true) }
            return
        }
        update(id) {
            $0.game = game
            $0.isUnavailable = false
        }
        feed.onPeople(Set(game.playerIds))
        // Not before: the server would refuse, and the listener would be of no use after that.
        guard games[id]?.canReadResults(feed.uid) == true, resultsCancels[id] == nil else { return }
        resultsCancels[id] = {}
        let cancel = feed.listenToResults(id) { [weak self] results in
            guard let self, self.resultsCancels[id] != nil else { return }
            if results == nil { self.resultsCancels.removeValue(forKey: id)?() }
            self.update(id) {
                $0.results = results
                $0.areResultsUnavailable = results == nil
            }
        }
        if resultsCancels[id] == nil { cancel() } else { resultsCancels[id] = cancel }
    }

    private func update(_ id: String, _ change: (inout FollowedGame) -> Void) {
        var followed = games[id] ?? FollowedGame()
        change(&followed)
        if games[id] != followed { games[id] = followed }
    }

    private func stopIfUnused(_ id: String) {
        if !onScreen.contains(id), openId != id { stop(id) }
    }

    private func stop(_ id: String) {
        gameCancels.removeValue(forKey: id)?()
        resultsCancels.removeValue(forKey: id)?()
    }

    deinit {
        gameCancels.values.forEach { $0() }
        resultsCancels.values.forEach { $0() }
    }
}

// MARK: - What the card says

struct PlayerScore: Identifiable, Equatable, Sendable {
    /// The player's uid.
    var id: String
    var name: String
    /// Right answers or points, or how many guesses were made or seconds needed.
    var score: Int
    var isWinner: Bool
    /// The score as it is shown, and for VoiceOver.
    var text: String
    var spoken: String
    /// The tiles of Word Guess.
    var pattern: [String] = []
    /// Shown under the name, such as the longest word in Word Hunt.
    var detail: String?
    /// The colors of the tries in Links.
    var linksPattern: [String] = []
    /// The highest tile in 2048 Sprint, shown as a badge.
    var topTile: Int?
}

enum TriviaText {
    static func played(_ count: Int) -> String {
        switch count {
        case 0: return "Nobody has played yet"
        case 1: return "1 person has played"
        default: return "\(count) people have played"
        }
    }

    static func points(_ score: Int) -> String { "\(score) out of \(TriviaGame.questionCount)" }

    /// "Logan won Trivia with 8 out of 10", as in the notification; see `resultText` in `games.ts`.
    static func winner(names: [String], score: Int) -> String {
        guard names.count > 1 else { return "\(names.first ?? "Someone") won Trivia with \(points(score))" }
        return "\(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1]) tied at Trivia with \(points(score))"
    }

    static let nobodyPlayed = "Nobody played this game"

    /// Every player's score, highest first.
    static func scores(playedIds: [String], scores: [String: Int], name: (String) -> String?) -> [PlayerScore] {
        let winners = TriviaGame.winners(playedIds: playedIds, scores: scores)
        return playedIds.enumerated()
            .compactMap { index, uid in scores[uid].map { (index, uid, $0) } }
            .sorted { ($1.2, $0.0) < ($0.2, $1.0) }
            .map {
                PlayerScore(
                    id: $0.1, name: shownName(name($0.1)), score: $0.2, isWinner: winners.contains($0.1),
                    text: "\($0.2)", spoken: points($0.2)
                )
            }
    }

    static func winnerText(_ scores: [PlayerScore]) -> String? {
        let winners = scores.filter(\.isWinner)
        return winners.first.map { winner(names: winners.map(\.name), score: $0.score) }
    }

    static func shownName(_ name: String?) -> String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Someone" : trimmed
    }
}

/// Everything a game card shows, as plain values.
struct GameCardState: Equatable, Sendable {
    var status: String
    /// Only once the game is finished.
    var scores: [PlayerScore] = []
    /// What the button says; nil without one.
    var action: String?

    static let play = "Play"
    /// For a game that was left; see `GameMode.canGoOn`.
    static let goOn = "Continue"
    static let seeResults = "See Results"

    init(status: String, scores: [PlayerScore] = [], action: String? = nil) {
        self.status = status
        self.scores = scores
        self.action = action
    }

    init(_ followed: FollowedGame?, mode: GameMode = .trivia(.mixed), uid: String, name: (String) -> String?) {
        guard let game = followed?.game else {
            self.init(status: followed?.isUnavailable == true ? "This game can't be opened right now" : "Loading…")
            return
        }
        if let bomb = game.bomb {
            self = WordBombText.card(game, bomb: bomb, uid: uid, name: name)
            return
        }
        if let live = game.live {
            self = QuickDrawText.card(game, live: live, uid: uid, name: name)
            return
        }
        let count = game.playedIds.count
        let played = mode.canGoOn ? WordGuessText.played(count) : TriviaText.played(count)
        if game.isFinished {
            guard !game.playedIds.isEmpty else {
                self.init(status: TriviaText.nobodyPlayed, action: Self.seeResults)
                return
            }
            var status: String?
            var scores: [PlayerScore] = []
            switch followed?.results {
            case .trivia(let results):
                scores = TriviaText.scores(playedIds: game.playedIds, scores: results.scores, name: name)
                status = TriviaText.winnerText(scores)
            case .wordGuess(let results):
                scores = WordGuessText.scores(playedIds: game.playedIds, patterns: results.patterns, name: name)
                status = scores.isEmpty ? nil : WordGuessText.winnerText(scores)
            case .gemBlitz(let results):
                scores = GemBlitzText.scores(playedIds: game.playedIds, scores: results.scores, name: name)
                status = GemBlitzText.winnerText(scores)
            case .wordHunt(let results):
                scores = WordHuntText.scores(playedIds: game.playedIds, results: results, name: name)
                status = WordHuntText.winnerText(scores)
            case .links(let results):
                scores = LinksText.scores(playedIds: game.playedIds, results: results, name: name)
                status = scores.isEmpty ? nil : LinksText.winnerText(scores)
            case .sprint2048(let results):
                scores = SprintText.scores(playedIds: game.playedIds, results: results, name: name)
                status = SprintText.winnerText(scores)
            case .sudokuMini(let results):
                scores = SudokuText.scores(playedIds: game.playedIds, results: results, name: name)
                status = SudokuText.winnerText(scores)
            case nil:
                break
            }
            self.init(status: status ?? "This game has ended", scores: scores, action: Self.seeResults)
        } else if game.playedIds.contains(uid) {
            self.init(status: "\(played). Waiting for the others.", action: Self.seeResults)
        } else if game.hasPlace(for: uid) {
            let isGoingOn = mode.canGoOn && game.playerIds.contains(uid)
            self.init(status: played, action: isGoingOn ? Self.goOn : Self.play)
        } else {
            self.init(status: "\(played). This game is full.")
        }
    }
}
