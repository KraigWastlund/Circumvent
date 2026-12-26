import Foundation

/// Someone waiting for a live game to begin.
struct LobbyPerson: Identifiable, Equatable, Sendable {
    /// The person's uid.
    var id: String
    var name: String
}

/// The lobby of a live game: everyone who has it open waits until the host starts it. The host is
/// whoever started the game, or the next one while that person is away; the server says who
/// (`firebase/functions/src/lobby.ts`). The same words as on Android; see `GameLobby.kt`.
enum GameLobby {
    static let minPlayers = 2
    static let play = "Play"
    static let needsPlayers = "Waiting for someone else to open the game…"

    static func people(_ uids: [String], uid: String, name: (String) -> String?) -> [LobbyPerson] {
        uids.map { LobbyPerson(id: $0, name: $0 == uid ? "You" : TriviaText.shownName(name($0))) }
    }

    /// What everyone waits for.
    static func hint(host: String, uid: String, count: Int, name: (String) -> String?) -> String {
        if host != uid { return "Waiting for \(TriviaText.shownName(name(host))) to start…" }
        return count < minPlayers ? needsPlayers : "Tap Play when everyone is here."
    }
}
