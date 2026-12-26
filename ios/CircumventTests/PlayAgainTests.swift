import SwiftUI
import XCTest
@testable import Circumvent

@MainActor
final class PlayAgainTests: XCTestCase {
    private func contract(_ name: String) throws -> NSDictionary {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("firebase/tests/gameContract.json")
        let all = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try XCTUnwrap((all?["playAgain"] as? [String: Any])?[name] as? NSDictionary)
    }

    private func encoded(_ mode: GameMode, rematchOf: String? = "game1") throws -> NSDictionary {
        let request = GameRepository.StartRequest(chatId: "chat1", mode: mode, rematchOf: rematchOf)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? NSDictionary)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testRequestsAreWhatTheFunctionExpects() throws {
        XCTAssertEqual(try encoded(.quickDraw), try contract("request"))
        XCTAssertEqual(try encoded(.trivia(.easy)), try contract("requestForTrivia"))
        XCTAssertNil(try encoded(.quickDraw, rematchOf: nil)["rematchOf"])
        let reply = try JSONSerialization.data(withJSONObject: contract("reply"))
        XCTAssertEqual(try JSONDecoder().decode(GameRepository.StartReply.self, from: reply).gameId, "game2")
    }

    func testOnlyGamesThatAreNotOnceADayHaveIt() {
        XCTAssertEqual(
            GameMode.menu.filter(\.canPlayAgain),
            [.trivia(.mixed), .gemBlitz, .wordHunt, .sprint2048, .wordBomb, .quickDraw]
        )
        for mode in GameMode.menu {
            let button = Rematches().button(chatId: "chat1", gameId: "game1", mode: mode, server: FakeRematchServer()) { _ in }
            XCTAssertEqual(button != nil, mode.canPlayAgain, mode.title)
        }
    }

    func testTappingTwiceAsksOnceAndOpensTheRematch() async {
        let server = FakeRematchServer()
        let rematches = Rematches()
        var started: [String] = []
        func button(_ gameId: String = "game1") -> PlayAgain? {
            rematches.button(chatId: "chat1", gameId: gameId, mode: .trivia(.hard), server: server) { started.append($0.gameId) }
        }
        let first = button()
        first?.onTap()
        first?.onTap()
        XCTAssertEqual(button()?.isStarting, true)
        XCTAssertEqual(button("game9")?.isStarting, false)
        await waitUntil { button()?.isStarting == false }
        XCTAssertEqual(started, ["game2"])
        XCTAssertEqual(server.asked, [.init(gameId: "game1", mode: .trivia(.hard))])
    }

    func testProblemShowsInItsGameUntilTheNextTry() async {
        let server = FakeRematchServer()
        server.failures = [.offline]
        let rematches = Rematches()
        var started: [String] = []
        func button(_ gameId: String = "game1") -> PlayAgain? {
            rematches.button(chatId: "chat1", gameId: gameId, mode: .quickDraw, server: server) { started.append($0.gameId) }
        }
        button()?.onTap()
        await waitUntil { button()?.problem != nil }
        XCTAssertEqual(button()?.problem, GameFailure.offline.message)
        XCTAssertEqual(button()?.isStarting, false)
        XCTAssertNil(button("game9")?.problem)
        XCTAssertEqual(started, [])

        button()?.onTap()
        XCTAssertNil(button()?.problem)
        await waitUntil { started == ["game2"] }
    }

    // MARK: On screen

    @Observable
    final class Host {
        var open: OpenGame?
        var appeared: [String] = []
        var disappeared: [String] = []
    }

    /// Keeps the first game it gets, as the games' screens do.
    private struct Game: View {
        @State var gameId: String
        let host: Host

        var body: some View {
            Text(gameId)
                .onAppear { host.appeared.append(gameId) }
                .onDisappear { host.disappeared.append(gameId) }
        }
    }

    private struct Screen: View {
        @Bindable var host: Host

        var body: some View {
            Color.clear.fullScreenCover(item: $host.open) { open in
                Group { Game(gameId: open.gameId, host: host) }.id(open.gameId)
            }
        }
    }

    /// The rematch takes the place of the last game without closing the screen.
    func testRematchOpensInTheSameScreen() async throws {
        let host = Host()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let root = UIHostingController(rootView: Screen(host: host))
        window.rootViewController = root
        window.makeKeyAndVisible()
        host.open = OpenGame(gameId: "game1", mode: .quickDraw)
        await waitUntil { host.appeared == ["game1"] && root.presentedViewController != nil }
        let screen = root.presentedViewController

        host.open = host.open?.rematch(.init(gameId: "game2"))
        await waitUntil { host.appeared == ["game1", "game2"] && host.disappeared == ["game1"] }
        XCTAssertTrue(root.presentedViewController === screen)
        XCTAssertEqual(host.open?.gameId, "game2")
        XCTAssertEqual(host.open?.mode, .quickDraw)
    }
}

private final class FakeRematchServer: GameRematching, @unchecked Sendable {
    struct Asked: Equatable {
        let gameId: String
        let mode: GameMode
    }

    var failures: [GameFailure] = []
    private(set) var asked: [Asked] = []

    @MainActor
    func playAgain(chatId: String, mode: GameMode, after gameId: String) async throws -> GameRepository.StartReply {
        asked.append(Asked(gameId: gameId, mode: mode))
        if !failures.isEmpty { throw failures.removeFirst() }
        return GameRepository.StartReply(gameId: "game2")
    }
}
