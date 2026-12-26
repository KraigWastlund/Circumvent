import Foundation

/// A move in 2048 Sprint: the side the tiles slide to. The raw values are what the server gets.
enum SprintMove: Int, CaseIterable, Sendable {
    case up, right, down, left

    /// The cells of each row or column, beginning at the side the tiles slide to.
    fileprivate var lines: [[Int]] {
        let size = SprintGame.size
        return (0..<size).map { line in
            (0..<size).map { place in
                switch self {
                case .up: return place * size + line
                case .right: return line * size + (size - 1 - place)
                case .down: return (size - 1 - place) * size + line
                case .left: return line * size + place
                }
            }
        }
    }
}

/// A game of 2048 Sprint. The server plays the moves again, as in `firebase/functions/src/sprint2048.ts`,
/// and that score counts. So everything here, down to the order in which random numbers are used, has
/// to be the same as there. The tests of both play the games in `firebase/tests/sprint2048.json`.
struct SprintGame: Equatable, Sendable {
    static let size = 4
    /// The game is over after this many. Nobody swipes that fast; it only keeps a made-up game short.
    static let maxMoves = 2000
    /// One new tile in this many is a 4; the others are a 2.
    private static let fourIn = 10

    /// The way of one tile in a move. Two that merge have the same `to`.
    struct Slide: Equatable, Sendable {
        var from: Int
        var to: Int
    }

    /// All that a move does, for the board to show.
    struct Turn: Equatable, Sendable {
        /// Every tile there was, also those that stay where they are.
        var slides: [Slide]
        /// Where two tiles became one.
        var merged: Set<Int>
        /// Where the new tile is, and its number.
        var added: Int
        var addedValue: Int
    }

    /// 16 tiles, row by row from the top left. 0 is an empty place.
    private(set) var board: [Int]
    private(set) var score = 0
    private(set) var moves: [SprintMove] = []
    private var random: SeededRandom

    init(seed: UInt32, board: [Int]? = nil) {
        random = SeededRandom(seed: seed)
        self.board = board ?? Array(repeating: 0, count: Self.size * Self.size)
        if board == nil {
            addTile()
            addTile()
        }
    }

    /// A game that was left, up to its last move, or to the first one that doesn't fit it.
    init(seed: UInt32, moves: [Int]) {
        self.init(seed: seed)
        for move in moves {
            guard let move = SprintMove(rawValue: move), play(move) != nil else { return }
        }
    }

    static func row(_ cell: Int) -> Int { cell / size }
    static func column(_ cell: Int) -> Int { cell % size }

    var topTile: Int { board.max() ?? 0 }

    var isOver: Bool {
        moves.count >= Self.maxMoves || !SprintMove.allCases.contains { Self.slid(board, $0).isMove }
    }

    /// Makes a move and adds the new tile. Nil, with nothing changed, when it does nothing or the game
    /// is over.
    mutating func play(_ move: SprintMove) -> Turn? {
        guard moves.count < Self.maxMoves else { return nil }
        let slid = Self.slid(board, move)
        guard slid.isMove else { return nil }
        board = slid.board
        score += slid.points
        moves.append(move)
        let added = addTile()
        return Turn(slides: slid.slides, merged: slid.merged, added: added, addedValue: board[added])
    }

    private struct Slid {
        var board = Array(repeating: 0, count: size * size)
        var slides: [Slide] = []
        var merged: Set<Int> = []
        var points = 0

        /// Whether the move does something: a tile slides or merges.
        var isMove: Bool { slides.contains { $0.from != $0.to } }
    }

    /// The board after a move, before the new tile. A tile that came from two doesn't merge again.
    private static func slid(_ board: [Int], _ move: SprintMove) -> Slid {
        var result = Slid()
        for cells in move.lines {
            let tiles = cells.filter { board[$0] > 0 }
            var next = 0
            for to in cells where next < tiles.count {
                let value = board[tiles[next]]
                result.slides.append(Slide(from: tiles[next], to: to))
                result.board[to] = value
                next += 1
                if next < tiles.count, board[tiles[next]] == value {
                    result.slides.append(Slide(from: tiles[next], to: to))
                    result.board[to] = value * 2
                    result.merged.insert(to)
                    result.points += value * 2
                    next += 1
                }
            }
        }
        return result
    }

    /// Always takes two random numbers, first for the place and then for the tile. So the tenth new
    /// tile, for one, is the same for everyone, whatever they played.
    @discardableResult
    private mutating func addTile() -> Int {
        let empty = board.indices.filter { board[$0] == 0 }
        let cell = empty[random.next(below: empty.count)]
        board[cell] = random.next(below: Self.fourIn) == 0 ? 4 : 2
        return cell
    }
}
