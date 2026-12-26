import SwiftUI

/// The button in the results of a game that can be played again. Nil in the environment of the others.
struct PlayAgain {
    var isStarting = false
    /// Why it didn't work.
    var problem: String?
    var onTap: () -> Void = {}
}

private struct PlayAgainKey: EnvironmentKey {
    static let defaultValue: PlayAgain? = nil
}

extension EnvironmentValues {
    var playAgain: PlayAgain? {
        get { self[PlayAgainKey.self] }
        set { self[PlayAgainKey.self] = newValue }
    }
}

/// Starting a rematch. `GameRepository` in the app.
protocol GameRematching: Sendable {
    /// Starts the next game after one that is over for this person, or gets the one someone else
    /// started that way. Throws a `GameFailure`.
    func playAgain(chatId: String, mode: GameMode, after gameId: String) async throws -> GameRepository.StartReply
}

/// Asks the server for the next game after one that is over. Everyone who does gets the same one.
@MainActor
@Observable
final class Rematches {
    private struct Request: Equatable {
        let id = UUID()
        let gameId: String
        var problem: String?
    }

    /// The last one. A problem only shows in the game it is about.
    private var request: Request?

    nonisolated init() {}

    /// Nil for a game without it.
    /// - Parameter onStarted: Gets the game to go to.
    func button(
        chatId: String, gameId: String, mode: GameMode, server: GameRematching,
        onStarted: @escaping @MainActor (GameRepository.StartReply) -> Void
    ) -> PlayAgain? {
        guard mode.canPlayAgain else { return nil }
        let own = request?.gameId == gameId ? request : nil
        return PlayAgain(isStarting: own != nil && own?.problem == nil, problem: own?.problem) { [weak self] in
            self?.start(chatId: chatId, gameId: gameId, mode: mode, server: server, onStarted: onStarted)
        }
    }

    private func start(
        chatId: String, gameId: String, mode: GameMode, server: GameRematching,
        onStarted: @escaping @MainActor (GameRepository.StartReply) -> Void
    ) {
        if let request, request.gameId == gameId, request.problem == nil { return }
        let asked = Request(gameId: gameId)
        request = asked
        Task {
            var problem: String?
            do {
                onStarted(try await server.playAgain(chatId: chatId, mode: mode, after: gameId))
            } catch {
                problem = (error as? GameFailure ?? .unknown).message
            }
            // Not when Play Again was tapped in another game meanwhile.
            guard request?.id == asked.id else { return }
            if problem == nil { request = nil } else { request?.problem = problem }
        }
    }
}

/// The results of a game, with Play Again always in reach where there is one.
struct GameResultsPage<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.playAgain) private var playAgain

    var body: some View {
        if let playAgain {
            GamePage {
                content
            } footer: {
                VStack(spacing: 8) {
                    if let problem = playAgain.problem {
                        Text(problem)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    GameButton(title: playAgain.isStarting ? "Starting…" : "Play Again", action: playAgain.onTap)
                        .disabled(playAgain.isStarting)
                }
            }
            .onChange(of: playAgain.problem) { _, problem in
                if let problem { AccessibilityNotification.Announcement(problem).post() }
            }
        } else {
            ScrollView {
                content
                    .frame(maxWidth: 600, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }
}

/// The game whose screen is open.
struct OpenGame: Identifiable, Equatable {
    /// Of the screen, which stays up when Play Again puts the next game in it.
    let id: String
    let gameId: String
    let mode: GameMode
    /// Set when a new game was asked for and this is the one the chat already has today.
    var today: TodaysGame?

    init(gameId: String, mode: GameMode, today: TodaysGame? = nil) {
        self.init(id: gameId, gameId: gameId, mode: mode, today: today)
    }

    private init(id: String, gameId: String, mode: GameMode, today: TodaysGame?) {
        self.id = id
        self.gameId = gameId
        self.mode = mode
        self.today = today
    }

    func rematch(_ started: GameRepository.StartReply) -> OpenGame {
        OpenGame(id: id, gameId: started.gameId, mode: mode, today: started.today)
    }
}
