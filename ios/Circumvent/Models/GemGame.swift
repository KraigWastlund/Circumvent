import Foundation

/// What a gem is, as one number: its color (0 to 5) plus 8 times what it does. A color bomb has
/// no color.
struct Gem: Equatable, Hashable, Sendable {
    enum Action: Int, Sendable { case plain, clearsRow, clearsColumn, bomb, colorBomb }

    static let colorCount = 6
    static let colorBomb = Gem(code: Action.colorBomb.rawValue * 8)

    let code: Int

    init(code: Int) { self.code = code }
    init(color: Int, action: Action = .plain) { code = color + action.rawValue * 8 }

    var action: Action { Action(rawValue: code / 8) ?? .plain }
    var color: Int? { action == .colorBomb ? nil : code % 8 }
}

/// The rules of Gem Blitz. The server plays the same moves again with
/// `firebase/functions/src/gemBlitz.ts`, and its score counts. So everything here, down to the
/// order in which random numbers are used, has to be the same as there. The tests of both play
/// the games in `firebase/tests/gemBlitz.json`.
struct GemGame: Equatable, Sendable {
    static let size = 8
    static let movesPerGame = 20
    static let pointsPerGem = 20
    private static let cellCount = size * size

    /// One gem's way down after a round of clearing. `from` is nil for a new gem.
    struct Drop: Equatable, Sendable {
        var from: Int?
        var to: Int
        var gem: Gem
        /// How many rows it falls.
        var rows: Int
    }

    /// One round of clearing gems. What falls into place after it can make the next one.
    struct Step: Equatable, Sendable {
        var cleared: [Int]
        /// What matches left behind, by cell.
        var specials: [Int: Gem]
        var points: Int
        /// Every gem that moves or is new, from the bottom of the leftmost column.
        var drops: [Drop] = []
    }

    struct Turn: Equatable, Sendable {
        var steps: [Step]
        /// No move was left, so the gems were dealt again.
        var wasReshuffled = false
    }

    /// Row by row from the top left.
    private(set) var board: [Gem]
    private(set) var score = 0
    /// Every move so far, for the server.
    private(set) var moves: [Int] = []
    /// Only for new gems, so the first one that falls is the same for everyone, and so on.
    private var refills: SeededRandom
    private var shuffles: SeededRandom

    init(seed: UInt32, board: [Gem]? = nil) {
        var random = SeededRandom(seed: seed)
        self.board = board ?? Self.newBoard(&random)
        refills = SeededRandom(seed: seed ^ 0x9E37_79B9)
        shuffles = SeededRandom(seed: seed ^ 0x51ED_270B)
    }

    /// A game that was left, up to its last move. Nil when the moves don't fit it.
    init?(seed: UInt32, moves: [Int]) {
        self.init(seed: seed)
        guard moves.count <= Self.movesPerGame else { return nil }
        for move in moves where play(move) == nil { return nil }
    }

    var movesLeft: Int { Self.movesPerGame - moves.count }

    // MARK: Moves

    /// A move swaps two neighbors. It is one number: twice the cell of the left or upper one, plus
    /// 1 when the other is below it instead of to its right. Nil when they aren't neighbors.
    static func move(from first: Int, to second: Int) -> Int? {
        let (low, high) = (min(first, second), max(first, second))
        let candidates = [low * 2, low * 2 + 1]
        return candidates.first { cells(of: $0)?.second == high }
    }

    static func cells(of move: Int) -> (first: Int, second: Int)? {
        guard (0..<cellCount * 2).contains(move) else { return nil }
        let cell = move / 2
        if move % 2 == 0 { return column(cell) < size - 1 ? (cell, cell + 1) : nil }
        return row(cell) < size - 1 ? (cell, cell + size) : nil
    }

    static func row(_ cell: Int) -> Int { cell / size }
    static func column(_ cell: Int) -> Int { cell % size }

    /// Whether a move does something: it makes a match, or has a color bomb in it.
    static func isAllowed(_ move: Int, on board: [Gem]) -> Bool {
        guard let (first, second) = cells(of: move) else { return false }
        if board[first] == .colorBomb || board[second] == .colorBomb { return true }
        var swapped = board
        swapped.swapAt(first, second)
        return !runs(in: swapped).isEmpty
    }

    static func allowedMoves(on board: [Gem]) -> [Int] {
        (0..<cellCount * 2).filter { isAllowed($0, on: board) }
    }

    /// Makes a move and lets everything fall. Nil, with nothing changed, when it isn't allowed.
    mutating func play(_ move: Int) -> Turn? {
        guard let (first, second) = Self.cells(of: move), Self.isAllowed(move, on: board) else { return nil }
        moves.append(move)
        board.swapAt(first, second)
        var steps: [Step] = []
        var next = colorBombStep(first, second) ?? matchStep(moved: [first, second], cascade: 1)
        while var step = next {
            score += step.points
            step.drops = clearAndRefill(step)
            steps.append(step)
            next = matchStep(moved: [], cascade: steps.count + 1)
        }
        let isStuck = Self.allowedMoves(on: board).isEmpty
        if isStuck { board = Self.reshuffled(board, &shuffles) }
        return Turn(steps: steps, wasReshuffled: isStuck)
    }

    // MARK: Matches

    /// Three or more gems of one color next to each other.
    private struct Run {
        var cells: [Int]
        var isRow: Bool
    }

    /// Those in rows from the top, then those in columns from the left.
    private static func runs(in board: [Gem]) -> [Run] {
        var runs: [Run] = []
        for isRow in [true, false] {
            for line in 0..<size {
                var cells: [Int] = []
                for place in 0..<size {
                    let cell = isRow ? line * size + place : place * size + line
                    if let start = cells.first, let color = board[cell].color, color == board[start].color {
                        cells.append(cell)
                        continue
                    }
                    if cells.count >= 3 { runs.append(Run(cells: cells, isRow: isRow)) }
                    cells = [cell]
                }
                if cells.count >= 3 { runs.append(Run(cells: cells, isRow: isRow)) }
            }
        }
        return runs
    }

    /// Runs that cross belong together.
    private static func groups(of runs: [Run]) -> [[Run]] {
        var groups: [[Run]] = []
        for run in runs {
            func crosses(_ group: [Run]) -> Bool { group.contains { !Set($0.cells).isDisjoint(with: run.cells) } }
            let crossing = groups.filter(crosses)
            groups = groups.filter { !crosses($0) } + [crossing.flatMap { $0 } + [run]]
        }
        return groups
    }

    /// The special gem a match leaves behind, and where: at the gem that was moved, or else at the
    /// crossing or in the middle.
    private func special(from group: [Run], moved: [Int]) -> (cell: Int, gem: Gem)? {
        let rows = Set(group.filter(\.isRow).flatMap(\.cells))
        let columns = Set(group.filter { !$0.isRow }.flatMap(\.cells))
        let length = group.map(\.cells.count).max() ?? 0
        // The first one, rows before columns.
        guard let longest = group.filter({ $0.cells.count == length })
            .min(by: { ($0.isRow ? 0 : 1, $0.cells[0]) < ($1.isRow ? 0 : 1, $1.cells[0]) }),
            let color = board[longest.cells[0]].color else { return nil }
        let movedCell = moved.first { rows.contains($0) || columns.contains($0) }
        if length >= 5 { return (movedCell ?? longest.cells[length / 2], .colorBomb) }
        if let crossing = rows.intersection(columns).min() {
            return (movedCell ?? crossing, Gem(color: color, action: .bomb))
        }
        guard length == 4 else { return nil }
        return (movedCell ?? longest.cells[2], Gem(color: color, action: longest.isRow ? .clearsRow : .clearsColumn))
    }

    private func cells(withColor color: Int) -> [Int] { board.indices.filter { board[$0].color == color } }

    /// What a gem takes with it when it is cleared.
    private func blast(of cell: Int) -> [Int] {
        let (row, column) = (Self.row(cell), Self.column(cell))
        switch board[cell].action {
        case .plain:
            return []
        case .clearsRow:
            return board.indices.filter { Self.row($0) == row }
        case .clearsColumn:
            return board.indices.filter { Self.column($0) == column }
        case .bomb:
            return board.indices.filter { abs(Self.row($0) - row) <= 1 && abs(Self.column($0) - column) <= 1 }
        case .colorBomb:
            // The color there is most of; the lowest number of those that tie.
            let counts = (0..<Gem.colorCount).map { cells(withColor: $0).count }
            return cells(withColor: counts.firstIndex(of: counts.max() ?? 0) ?? 0)
        }
    }

    /// `cells`, and everything that special gems among them take along. `spent` ones do nothing more.
    private func withBlasts(_ cells: [Int], spent: [Int] = []) -> Set<Int> {
        var cleared = Set(cells)
        var waiting = Array(cleared.subtracting(spent))
        while let cell = waiting.popLast() {
            for other in blast(of: cell) where cleared.insert(other).inserted { waiting.append(other) }
        }
        return cleared
    }

    /// A color bomb clears the color it was swapped with; two of them clear the whole board.
    private func colorBombStep(_ first: Int, _ second: Int) -> Step? {
        let bombs = [first, second].filter { board[$0] == .colorBomb }
        guard !bombs.isEmpty else { return nil }
        let color = [first, second].compactMap { board[$0].color }.first
        let targets = color.map { bombs + cells(withColor: $0) } ?? Array(board.indices)
        return step(clearing: withBlasts(targets, spent: bombs), specials: [:], cascade: 1)
    }

    private func matchStep(moved: [Int], cascade: Int) -> Step? {
        let groups = Self.groups(of: Self.runs(in: board))
        guard !groups.isEmpty else { return nil }
        let specials = groups.compactMap { special(from: $0, moved: moved) }
        return step(
            clearing: withBlasts(groups.flatMap { $0 }.flatMap(\.cells)),
            specials: Dictionary(uniqueKeysWithValues: specials.map { ($0.cell, $0.gem) }), cascade: cascade
        )
    }

    private func step(clearing cleared: Set<Int>, specials: [Int: Gem], cascade: Int) -> Step {
        Step(cleared: cleared.sorted(), specials: specials, points: cleared.count * Self.pointsPerGem * cascade)
    }

    /// New gems come column by column from the left, and in a column from the bottom.
    private mutating func clearAndRefill(_ step: Step) -> [Drop] {
        let cleared = Set(step.cleared)
        var drops: [Drop] = []
        for column in 0..<Self.size {
            var target = (Self.size - 1) * Self.size + column
            for cell in stride(from: target, through: column, by: -Self.size) {
                guard let gem = step.specials[cell] ?? (cleared.contains(cell) ? nil : board[cell]) else { continue }
                if cell != target {
                    drops.append(Drop(from: cell, to: target, gem: gem, rows: (target - cell) / Self.size))
                }
                board[target] = gem
                target -= Self.size
            }
            guard target >= 0 else { continue }
            let missing = Self.row(target) + 1
            for cell in stride(from: target, through: column, by: -Self.size) {
                let gem = Gem(color: refills.next(below: Gem.colorCount))
                drops.append(Drop(from: nil, to: cell, gem: gem, rows: missing))
                board[cell] = gem
            }
        }
        return drops
    }

    // MARK: Boards

    /// A board without matches and with a move to make.
    private static func newBoard(_ random: inout SeededRandom) -> [Gem] {
        while true {
            var board: [Gem] = []
            for cell in 0..<cellCount {
                let colors = (0..<Gem.colorCount).filter { color in
                    !(column(cell) >= 2 && board[cell - 1].color == color && board[cell - 2].color == color)
                        && !(row(cell) >= 2 && board[cell - size].color == color && board[cell - 2 * size].color == color)
                }
                board.append(Gem(color: colors[random.next(below: colors.count)]))
            }
            if !allowedMoves(on: board).isEmpty { return board }
        }
    }

    /// The same gems in other places, without matches and with a move to make.
    private static func reshuffled(_ board: [Gem], _ random: inout SeededRandom) -> [Gem] {
        for _ in 0..<100 {
            var result = board
            for cell in stride(from: cellCount - 1, to: 0, by: -1) {
                result.swapAt(cell, random.next(below: cell + 1))
            }
            if runs(in: result).isEmpty, !allowedMoves(on: result).isEmpty { return result }
        }
        return newBoard(&random)
    }
}

/// Mulberry32, as in `gemBlitz.ts`.
struct SeededRandom: Equatable, Sendable {
    private var state: UInt32

    init(seed: UInt32) { state = seed }

    mutating func next(below count: Int) -> Int {
        state = state &+ 0x6D2B_79F5
        var mixed = (state ^ (state >> 15)) &* (state | 1)
        mixed = (mixed &+ ((mixed ^ (mixed >> 7)) &* (mixed | 61))) ^ mixed
        return Int((mixed ^ (mixed >> 14)) % UInt32(count))
    }
}
