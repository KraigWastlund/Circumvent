import SwiftUI
import XCTest
@testable import Circumvent

/// Draws the game card and screens with placeholder content, and keeps the pictures with the
/// test results, so they can be looked at without playing a game.
@MainActor
final class GamePictureTests: XCTestCase {
    private enum Look: String, CaseIterable {
        case light, dark, largeText

        var style: UIUserInterfaceStyle { self == .dark ? .dark : .light }
        var textSize: UIContentSizeCategory { self == .largeText ? .accessibilityExtraLarge : .large }
    }

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
    private var window: UIWindow?

    override func setUp() async throws {
        UIView.setAnimationsEnabled(false)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        UIView.setAnimationsEnabled(true)
    }

    // MARK: Card

    func testCard() async throws {
        for look in Look.allCases {
            try await keep(
                ThreadPreview { rows(style: .bubbles) }, name: "card", look: look
            )
        }
        // The rest of the finished card, which doesn't fit on a phone.
        try await keep(ThreadPreview { rows(style: .bubbles) }, name: "card-end", look: .largeText, scrolledTo: 1)
    }

    func testCardOfEveryLevel() async throws {
        for look in Look.allCases {
            for (part, levels) in [("easy-medium", [TriviaLevel.easy, .medium]), ("hard-mixed", [.hard, .mixed])] {
                try await keep(ThreadPreview {
                    ForEach(levels, id: \.self) { level in
                        self.row(.bubbles, id: level.rawValue, isOutgoing: false, card: self.card(TriviaGame(), level: level))
                    }
                }, name: "card-\(part)", look: look)
            }
        }
    }

    func testCardWithAWholeChatOf16() async throws {
        let players = (1...16).map { "Player \($0)" }
        let game = TriviaGame(isFinished: true, playerIds: players, playedIds: players)
        for (name, scores) in [
            ("card-16", Dictionary(uniqueKeysWithValues: players.enumerated().map { ($1, max(0, 10 - $0)) })),
            ("card-16-tied", Dictionary(uniqueKeysWithValues: players.map { ($0, 7) })),
        ] {
            let followed = FollowedGame(game: game, results: .trivia(TriviaResults(questions: [], scores: scores)))
            let info = GameCardInfo(mode: .trivia(.mixed), state: GameCardState(followed, uid: "Player 1") { $0 }, onOpen: {})
            try await keep(ThreadPreview { row(.bubbles, id: "a", isOutgoing: true, card: info) }, name: name, look: .light)
        }
    }

    func testCardInEveryThreadStyle() async throws {
        for look in [Look.light, .dark] {
            for style in ThreadStyle.allCases {
                try await keep(ThreadPreview { rows(style: style) }, name: "card-\(style.rawValue)", look: look)
            }
        }
    }

    // MARK: Screens

    func testReady() async throws {
        for look in Look.allCases {
            let play = GamePlay(chatId: "c", gameId: "g", server: PictureServer())
            try await keepSheet(play, TriviaGame(playerIds: ["ben"], playedIds: ["ben"]), name: "ready", look: look)
        }
    }

    func testQuestion() async throws {
        for look in Look.allCases {
            let play = GamePlay(chatId: "c", gameId: "g", server: PictureServer())
            play.play()
            await wait { play.session.phase == .answering }
            for pick in [0, 1] {
                play.choose(pick)
                play.next()
            }
            play.choose(1)
            try await keepSheet(play, TriviaGame(playerIds: ["ann"]), name: "question", look: look)
        }
    }

    func testResults() async throws {
        for look in Look.allCases {
            for (part, offset) in [("results", 0.0), ("results-answers", 1.0)] {
                let server = PictureServer()
                let play = GamePlay(chatId: "c", gameId: "g", server: server)
                play.play()
                await wait { play.session.phase == .answering }
                for pick in FakeGameServer.result.picks {
                    play.choose(pick)
                    play.next()
                }
                await wait { play.session.phase == .results }
                try await keepSheet(play, Self.finished, name: part, look: look, scrolledTo: offset)
            }
        }
    }

    // MARK: Word Guess

    private static let wordResult = WordResult(
        word: "apple", guesses: ["crane", "paper", "apple"], marks: ["aapac", "ppcpa", "ccccc"],
        patterns: [
            "ann": ["aapac", "ppcpa", "ccccc"], "ben": Array(repeating: "aapac", count: 6), "cat": ["ppcpa", "ccccc"],
        ],
        finished: true
    )

    func testWordGuessCard() async throws {
        let results = GameResults.wordGuess(WordGuessResults(word: "apple", patterns: Self.wordResult.patterns))
        for look in Look.allCases {
            try await keep(ThreadPreview {
                ForEach([TriviaGame(playerIds: ["ann"]), Self.finished], id: \.isFinished) { game in
                    let followed = FollowedGame(game: game, results: game.isFinished ? results : nil)
                    let state = GameCardState(followed, mode: .wordGuess, uid: "ann") { Self.names[$0] }
                    self.row(.bubbles, id: "\(game.isFinished)", isOutgoing: game.isFinished,
                             card: GameCardInfo(mode: .wordGuess, state: state, onOpen: {}))
                }
            }, name: "word-card", look: look)
        }
    }

    func testWordGuessScreens() async throws {
        let guessing = WordGuessContent.guessing(.init(
            board: WordBoard(guesses: ["crane", "paper"], marks: ["aapac", "ppcpa"]), typed: "app",
            message: "Not enough letters"
        ))
        let ready = WordGuessContent.ready(.init(played: WordGuessText.played(1), canPlay: true))
        var session = WordGuessSession()
        session.entered(.result(Self.wordResult))
        let results = WordGuessContent(
            session: session, followed: FollowedGame(game: Self.finished), uid: "ann", name: { Self.names[$0] }
        )
        for look in Look.allCases {
            for (name, content) in [("word-ready", ready), ("word-guessing", guessing), ("word-results", results)] {
                try await keep(NavigationStack {
                    WordGuessScreen(content: content)
                        .navigationTitle(WordGuess.title)
                        .navigationBarTitleDisplayMode(.inline)
                }, name: name, look: look)
            }
        }
    }

    // MARK: Links

    private static let linksResults = LinksResults(
        groups: [
            LinksGroup(level: .yellow, name: "On a playground", words: ["Monkey bars", "Seesaw", "Sandbox", "Jungle gym"]),
            LinksGroup(level: .green, name: "Candy bars", words: ["Snickers", "Twix", "Milky Way", "KitKat"]),
            LinksGroup(level: .blue, name: "Dinosaurs and such", words: ["Triceratops", "Raptor", "T. rex", "Pterodactyl"]),
            LinksGroup(level: .purple, name: "___ ring", words: ["Ear", "Key", "Nose", "Onion"]),
        ],
        patterns: [
            "ann": ["0111", "1111", "0000", "2222", "3333"], "ben": ["0123", "0112", "0122", "0133"],
            "cat": ["0123", "0000", "0112", "1111", "2223", "2222", "3333"],
        ],
        seconds: ["ann": 125, "ben": 61, "cat": 3725]
    )

    func testLinksCard() async throws {
        let results = GameResults.links(Self.linksResults)
        for look in Look.allCases {
            try await keep(ThreadPreview {
                ForEach([TriviaGame(playerIds: ["ann"]), Self.finished], id: \.isFinished) { game in
                    let followed = FollowedGame(game: game, results: game.isFinished ? results : nil)
                    let state = GameCardState(followed, mode: .links, uid: "ann") { Self.names[$0] }
                    self.row(.bubbles, id: "\(game.isFinished)", isOutgoing: game.isFinished,
                             card: GameCardInfo(mode: .links, state: state, onOpen: {}))
                }
            }, name: "links-card", look: look)
        }
    }

    func testLinksScreens() async throws {
        let groups = Self.linksResults.groups
        let words = [groups[0], groups[2], groups[3]].flatMap(\.words)
        let playing = LinksContent.playing(.init(
            found: [groups[1]], words: (0..<12).map { words[$0 * 5 % 12] }, selected: ["Seesaw", "Triceratops", "Ear"],
            mistakesLeft: 3, startedAt: Date().addingTimeInterval(-125), message: "One away!"
        ))
        let ready = LinksContent.ready(.init(played: WordGuessText.played(1), canPlay: true))
        let results = LinksContent(
            session: LinksSession(), followed: FollowedGame(game: Self.finished, results: .links(Self.linksResults)),
            uid: "ann", name: { Self.names[$0] }
        )
        for look in Look.allCases {
            for (name, content) in [("links-ready", ready), ("links-playing", playing), ("links-results", results)] {
                try await keep(NavigationStack {
                    LinksScreen(content: content)
                        .navigationTitle(Links.title)
                        .navigationBarTitleDisplayMode(.inline)
                }, name: name, look: look)
            }
        }
    }

    // MARK: Sudoku Mini

    private static let sudokuPuzzle = SudokuMini.digits("426503350204510040040000000000000100")!

    func testSudokuCard() async throws {
        let puzzle = Self.sudokuPuzzle
        let results = GameResults.sudokuMini(SudokuResults(
            puzzle: puzzle, solution: try XCTUnwrap(SudokuMini.solve(puzzle)),
            seconds: ["ann": 115, "ben": 140, "cat": 3725], mistakes: ["ann": 1, "ben": 0, "cat": 12],
            hints: ["ann": 1, "ben": 0, "cat": 0]
        ))
        for look in Look.allCases {
            try await keep(ThreadPreview {
                ForEach([TriviaGame(playerIds: ["ann"]), Self.finished], id: \.isFinished) { game in
                    let followed = FollowedGame(game: game, results: game.isFinished ? results : nil)
                    let state = GameCardState(followed, mode: .sudokuMini, uid: "ann") { Self.names[$0] }
                    self.row(.bubbles, id: "\(game.isFinished)", isOutgoing: game.isFinished,
                             card: GameCardInfo(mode: .sudokuMini, state: state, onOpen: {}))
                }
            }, name: "sudoku-card", look: look)
        }
        let content = SudokuContent(
            session: SudokuSession(), followed: FollowedGame(game: Self.finished, results: results), uid: "ann",
            name: { Self.names[$0] }
        )
        try await keepSudoku(content, name: "sudoku-results")
    }

    func testSudokuScreens() async throws {
        try await keepSudoku(.ready(.init(played: WordGuessText.played(1), canPlay: true)), name: "sudoku-ready")
        var game = try XCTUnwrap(SudokuGame(puzzle: Self.sudokuPuzzle))
        let empty = game.puzzle.indices.filter { !game.isGiven($0) }
        for cell in empty.prefix(4) { game.enter(game.solution[cell], in: cell) }
        for digit in 1...SudokuMini.size { game.note(digit, in: empty[6]) }
        for digit in [2, 5] { game.note(digit, in: empty[9]) }
        let wrong = empty[12]
        game.enter(game.solution[wrong] % SudokuMini.size + 1, in: wrong)
        let board = SudokuContent.Board(
            game: game, selected: wrong, isNoting: true, startedAt: Date().addingTimeInterval(-75),
            message: "\(game.digits[wrong]) is wrong: +10 seconds"
        )
        try await keepSudoku(.playing(board), name: "sudoku-playing")
    }

    private func keepSudoku(_ content: SudokuContent, name: String) async throws {
        for look in Look.allCases {
            try await keep(NavigationStack {
                SudokuScreen(content: content)
                    .navigationTitle(SudokuMini.title)
                    .navigationBarTitleDisplayMode(.inline)
            }, name: name, look: look)
        }
    }

    // MARK: Word Bomb

    private static func bomb(players: Int = 3, holder: String = "ann", last: BombEvent? = nil) -> BombState {
        let people = ["ann", "ben", "cat"] + (3..<max(players, 3)).map { "p\($0)" }
        return BombState(
            round: 2, circle: people, players: people,
            lives: Dictionary(uniqueKeysWithValues: people.enumerated().map { ($1, 3 - $0 % 4) }), turn: 7,
            current: BombTurn(uid: holder, combo: "ation", startsAt: 0, endsAt: 10_000), last: last, wins: ["ben": 1]
        )
    }

    private static func bombContent(
        _ bomb: BombState, session: WordBombSession = WordBombSession(), isFinished: Bool = false
    ) -> WordBombContent {
        let game = TriviaGame(isFinished: isFinished, playerIds: bomb.circle, playedIds: bomb.players, bomb: bomb)
        return WordBombContent(session: session, followed: FollowedGame(game: game), uid: "ann") { names[$0] }
    }

    func testWordBombCard() async throws {
        var over = Self.bomb()
        over.current = nil
        let games = [
            TriviaGame(playerIds: over.circle, playedIds: over.circle, bomb: Self.bomb(holder: "cat")),
            TriviaGame(isFinished: true, playerIds: over.circle, playedIds: over.circle, bomb: over),
        ]
        for look in Look.allCases {
            try await keep(ThreadPreview {
                ForEach(games, id: \.isFinished) { game in
                    let state = GameCardState(FollowedGame(game: game), mode: .wordBomb, uid: "ann") { Self.names[$0] }
                    self.row(.bubbles, id: "\(game.isFinished)", isOutgoing: game.isFinished,
                             card: GameCardInfo(mode: .wordBomb, state: state, onOpen: {}))
                }
            }, name: "bomb-card", look: look)
        }
    }

    func testWordBombScreens() async throws {
        var over = Self.bomb(last: .boom(uid: "cat", combo: "er"))
        over.current = nil
        over.winner = "ben"
        var watching = Self.bomb(players: 16, holder: "cat", last: .boom(uid: "ann", combo: "er"))
        watching.lives["ann"] = 0
        let refused = WordBombSession(typed: "STATIONS", problem: "STATIONS was already used this round", refusals: 1)
        let contents = [
            ("bomb-first", Self.bombContent(BombState(circle: ["ann"]))),
            ("bomb-host", Self.bombContent(BombState(circle: ["ann", "ben", "cat"], host: "ann"))),
            ("bomb-guest", Self.bombContent(BombState(circle: ["ben", "ann"], host: "ben"))),
            ("bomb-turn", Self.bombContent(Self.bomb(last: .found(uid: "ben", word: "station")), session: refused)),
            ("bomb-watching", Self.bombContent(watching)),
            ("bomb-between", Self.bombContent(over)),
            ("bomb-ended", Self.bombContent(over, isFinished: true)),
        ]
        for look in Look.allCases {
            for (name, content) in contents {
                try await keep(NavigationStack {
                    WordBombScreen(content: content, avatar: { uid in
                        MessageSenderAvatar(name: Self.names[uid] ?? "Placeholder", colorHex: AvatarPalette.colors[2], photoURL: nil)
                    }, now: { 4_000 })
                        .navigationTitle(WordBomb.title)
                        .navigationBarTitleDisplayMode(.inline)
                }, name: name, look: look)
            }
        }
    }

    // MARK: Quick Draw

    private static let house: [StrokePart] = [
        (DrawColor.brown, [250, 500, 750, 500, 750, 850, 250, 850, 250, 500]), (.red, [200, 520, 500, 250, 800, 520]),
        (.blue, [320, 600, 420, 600, 420, 700, 320, 700, 320, 600]), (.yellow, [850, 150]), (.green, [50, 860, 950, 860]),
    ].enumerated().map { StrokePart(round: 3, stroke: $0, part: 0, color: $1.0, points: $1.1) }

    private static func drawContent(
        _ live: DrawLive, uid: String = "ann", isFinished: Bool = false, change: (inout QuickDrawSession) -> Void = { _ in }
    ) -> QuickDrawContent {
        var session = QuickDrawSession(isJoined: true, secondsLeft: 27)
        session.canvas = DrawCanvas(round: 3, parts: house)
        session.word = .init(round: 3, text: "gingerbread house")
        session.guesses = ["barn", "a very long guess that is cut off here", "shed"].enumerated().map {
            WrongGuess(id: "\($0)", uid: ["ben", "cat", "ann"][$0], text: $1)
        }
        change(&session)
        let game = TriviaGame(isFinished: isFinished, playerIds: ["ann", "ben", "cat"], playedIds: ["ann", "ben", "cat"], live: live)
        return QuickDrawContent(session: session, followed: FollowedGame(game: game), uid: uid) { names[$0] }
    }

    func testQuickDrawCard() async throws {
        let live = DrawLive(phase: .drawing, round: 3, scores: ["ann": 230, "ben": 80], drawerId: "ben")
        for look in Look.allCases {
            try await keep(ThreadPreview {
                ForEach([false, true], id: \.self) { isFinished in
                    let game = TriviaGame(isFinished: isFinished, playerIds: ["ann", "ben"], playedIds: ["ann", "ben"], live: live)
                    let state = GameCardState(FollowedGame(game: game), mode: .quickDraw, uid: "ann") { Self.names[$0] }
                    self.row(.bubbles, id: "\(isFinished)", isOutgoing: isFinished,
                             card: GameCardInfo(mode: .quickDraw, state: state, onOpen: {}))
                }
            }, name: "draw-card", look: look)
        }
    }

    func testQuickDrawScreens() async throws {
        let drawing = DrawLive(
            phase: .drawing, round: 3, scores: ["ann": 230, "ben": 80], drawerId: "ben", lengths: [11, 5]
        )
        var own = drawing
        own.drawerId = "ann"
        var reveal = drawing
        reveal.phase = .reveal
        reveal.word = "gingerbread house"
        reveal.winnerId = "ann"
        reveal.points = ["ann": 92, "ben": 42]
        var ownReveal = reveal
        ownReveal.drawerId = "ann"
        ownReveal.winnerId = "ben"
        let contents = [
            ("draw-waiting", Self.drawContent(DrawLive())),
            ("draw-host", Self.drawContent(DrawLive(lobby: DrawLobby(host: "ann", here: ["ann", "ben", "cat"])))),
            ("draw-guest", Self.drawContent(DrawLive(lobby: DrawLobby(host: "ben", here: ["ben", "ann"])))),
            ("draw-drawer", Self.drawContent(own)),
            ("draw-drawer-typing", Self.drawContent(own) {
                $0.guesses = [WrongGuess(id: "1", uid: "ben", text: "barn")]
                $0.drafts = [GuessDraft(uid: "cat", text: "a very long guess that goes on and on"), GuessDraft(uid: "ben", text: "hou")]
            }),
            ("draw-drawer-erasing", Self.drawContent(own) {
                $0.isErasing = true
                $0.canvas.parts.append(StrokePart(round: 3, stroke: 5, part: 0, color: .eraser, points: [150, 780, 600, 620]))
            }),
            ("draw-drawer-empty", Self.drawContent(own) { $0.guesses = [] }),
            ("draw-guesser", Self.drawContent(drawing) { $0.missed = "shed" }),
            ("draw-reveal", Self.drawContent(reveal)),
            ("draw-reveal-drawer", Self.drawContent(ownReveal)),
            ("draw-ended", Self.drawContent(reveal, isFinished: true)),
        ]
        for look in Look.allCases {
            for (name, content) in contents {
                try await keep(NavigationStack {
                    QuickDrawScreen(content: content)
                        .navigationTitle(QuickDraw.title)
                        .navigationBarTitleDisplayMode(.inline)
                }, name: name, look: look)
            }
        }
    }

    // MARK: - Placeholder content

    private static let names = ["ann": "Ann", "ben": "Ben", "cat": "Catherine Placeholder-Longname"]
    private static let finished = TriviaGame(
        isFinished: true, playerIds: ["ann", "ben", "cat"], playedIds: ["ann", "ben", "cat"]
    )
    private static let scores = ["ann": 8, "ben": 6, "cat": 8]

    private final class PictureServer: GamePlaying {
        static let questions = FakeGameServer.answered.map {
            AnsweredTriviaQuestion(
                text: "\($0.text), which is long enough to need more than one line on a phone",
                choices: ["Choice A", "Choice B", "Choice C, which is longer than the other choices are", "Choice D"],
                answer: $0.answer
            )
        }

        func join(chatId: String, gameId: String) async throws -> GameEntry {
            .questions(Self.questions.map { TriviaQuestion(text: $0.text, choices: $0.choices) })
        }

        func submit(chatId: String, gameId: String, answers: [Int]) async throws -> TriviaResult {
            TriviaResult(
                score: 8, picks: answers, questions: Self.questions, scores: GamePictureTests.scores, finished: true
            )
        }
    }

    private func card(_ game: TriviaGame, level: TriviaLevel = .mixed, scores: [String: Int]? = nil) -> GameCardInfo {
        let followed = FollowedGame(game: game, results: scores.map { .trivia(TriviaResults(questions: [], scores: $0)) })
        return GameCardInfo(mode: .trivia(level), state: GameCardState(followed, uid: "ann") { Self.names[$0] }, onOpen: {})
    }

    @ViewBuilder
    private func rows(style: ThreadStyle) -> some View {
        row(style, id: "a", isOutgoing: false, card: card(TriviaGame(playerIds: ["ben"], playedIds: ["ben"])))
        row(style, id: "b", isOutgoing: true, card: card(Self.finished, scores: Self.scores))
    }

    @ViewBuilder
    private func row(_ style: ThreadStyle, id: String, isOutgoing: Bool, card: GameCardInfo) -> some View {
        let message = Message(
            id: id, chatId: "c", senderId: isOutgoing ? "ann" : "ben", type: .text,
            text: "Ann started Trivia. Update Yak Yak to play.", game: Self.message(card.mode, id: id), createdAt: Date()
        )
        let name = isOutgoing ? "Ann" : "Ben"
        let avatar = MessageSenderAvatar(name: name, colorHex: AvatarPalette.colors[isOutgoing ? 0 : 3], photoURL: nil)
        if style == .bubbles {
            MessageBubbleView(
                message: message, isOutgoing: isOutgoing, senderName: name, showSenderName: !isOutgoing,
                senderAvatar: isOutgoing ? nil : avatar, gameCard: card
            )
        } else {
            StyledMessageRow(style: style, message: message, senderName: name, senderAvatar: avatar, gameCard: card)
        }
    }

    private static func message(_ mode: GameMode, id: String) -> GameCard {
        switch mode {
        case .trivia(let level): return .trivia(gameId: id, level: level)
        case .wordGuess: return .wordGuess(gameId: id)
        case .gemBlitz: return .gemBlitz(gameId: id)
        case .wordHunt: return .wordHunt(gameId: id)
        case .links: return .links(gameId: id)
        case .sprint2048: return .sprint2048(gameId: id)
        case .sudokuMini: return .sudokuMini(gameId: id)
        case .wordBomb: return .wordBomb(gameId: id)
        case .quickDraw: return .quickDraw(gameId: id)
        }
    }

    func testPlayAgain() async throws {
        let scores = QuickDrawText.scores(playedIds: ["ann", "ben"], scores: ["ann": 340, "ben": 220]) { Self.names[$0] }
        for look in Look.allCases {
            for (name, button) in [
                ("play-again", PlayAgain()), ("play-again-failed", PlayAgain(problem: GameFailure.offline.message)),
            ] {
                let screen = QuickDrawScreen(content: .ended(status: QuickDrawText.result(scores), scores: scores))
                try await keep(NavigationStack { screen }.environment(\.playAgain, button), name: name, look: look)
            }
        }
    }

    private struct ThreadPreview<Rows: View>: View {
        @ViewBuilder let rows: Rows

        var body: some View {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) { rows }
                        .padding(12)
                }
                .appScreenBackground()
                .navigationTitle("Placeholder chat")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }

    // MARK: - Drawing

    private struct SheetPreview: View {
        let play: GamePlay
        let game: TriviaGame

        var body: some View {
            Color.appBackground
                .ignoresSafeArea()
                .sheet(isPresented: .constant(true)) {
                    GameSheet(
                        play: play,
                        level: .mixed,
                        followed: FollowedGame(game: game),
                        uid: "ann",
                        name: { GamePictureTests.names[$0] },
                        listenToCard: { _ in {} }
                    )
                }
        }
    }

    private func keepSheet(
        _ play: GamePlay, _ game: TriviaGame, name: String, look: Look, scrolledTo part: Double = 0
    ) async throws {
        try await keep(SheetPreview(play: play, game: game), name: name, look: look, isSheet: true, scrolledTo: part)
    }

    /// Shows the view in a real window, because scroll views and bars aren't drawn without one.
    private func keep(
        _ view: some View, name: String, look: Look, isSheet: Bool = false, scrolledTo part: Double = 0
    ) async throws {
        window?.isHidden = true
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        self.window = window
        window.overrideUserInterfaceStyle = look.style
        window.traitOverrides.preferredContentSizeCategory = look.textSize
        let root = UIHostingController(rootView: view)
        window.rootViewController = root
        window.makeKeyAndVisible()
        if isSheet {
            await wait { root.presentedViewController?.viewIfLoaded?.window != nil }
            XCTAssertEqual(root.presentedViewController?.traitCollection.preferredContentSizeCategory, look.textSize)
        }
        try await Task.sleep(for: .milliseconds(700))
        if part > 0 {
            let scrollView = try XCTUnwrap(Self.scrollView(in: root.presentedViewController?.view ?? root.view))
            let end = scrollView.contentSize.height + scrollView.adjustedContentInset.bottom - scrollView.bounds.height
            scrollView.contentOffset.y = max(end * part, -scrollView.adjustedContentInset.top)
            try await Task.sleep(for: .milliseconds(300))
        }

        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        XCTAssertEqual(image.size, scene.screen.bounds.size)
        XCTAssertGreaterThan(try colors(in: image), 8, "\(name) \(look.rawValue) is almost one flat color")
        let attachment = XCTAttachment(image: image)
        attachment.name = "\(name)-\(look.rawValue)-\(device)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        if let scrollView = view as? UIScrollView { return scrollView }
        return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
    }

    /// How many different colors a small copy of the picture has.
    private func colors(in image: UIImage) throws -> Int {
        let side = 100
        var pixels = [UInt32](repeating: 0, count: side * side)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .high
        context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: side, height: side))
        return Set(pixels).count
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(condition())
    }
}
