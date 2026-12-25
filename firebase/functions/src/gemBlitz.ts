/**
 * The rules and wording of Gem Blitz: everyone in a chat plays the same board of gems, with 20
 * moves to score as much as they can. Playing it goes through games.ts, like Trivia.
 *
 * The apps play the game themselves and send only their moves. The server plays them again here,
 * and that score counts. So everything below, down to the order in which random numbers are used,
 * has to be the same as in the apps (GemGame.swift). firebase/tests/gemBlitz.json has examples
 * that the tests of all of them use.
 */
import {memberLabel} from "./systemMessages";

/** `kind` of a game of Gem Blitz. */
export const GEM_BLITZ_KIND = "gemBlitz";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const GEM_BLITZ_NAME = "Gem Blitz";
export const MOVES_PER_GAME = 20;
/** Times the cascade: 1 for the match itself, 2 for what falls into place after it, and so on. */
export const POINTS_PER_GEM = 20;
export const BOARD_SIZE = 8;
const CELL_COUNT = BOARD_SIZE * BOARD_SIZE;
const COLOR_COUNT = 6;
/** Seeds are whole numbers below this. */
export const SEED_LIMIT = 2 ** 32;

/**
 * What a gem is: its color (0 to 5) plus 8 times what it does. A color bomb has no color.
 * A board is 64 of them, row by row from the top left.
 */
export const GEM = {plain: 0, clearsRow: 1, clearsColumn: 2, bomb: 3, colorBomb: 4} as const;
export const COLOR_BOMB = GEM.colorBomb * 8;

const colorOf = (gem: number): number => (gem >= COLOR_BOMB ? -1 : gem % 8);
const actionOf = (gem: number): number => Math.floor(gem / 8);
const rowOf = (cell: number): number => Math.floor(cell / BOARD_SIZE);
const columnOf = (cell: number): number => cell % BOARD_SIZE;

// ---------------------------------------------------------------
// Random numbers
// ---------------------------------------------------------------

/** Gives a whole number from 0 up to, not including, `count`. */
type Random = (count: number) => number;

/** Mulberry32, which needs only 32-bit numbers and so is the same in every language. */
export function randomFrom(seed: number): Random {
  let state = seed | 0;
  return (count) => {
    state = (state + 0x6d2b79f5) | 0;
    let mixed = Math.imul(state ^ (state >>> 15), state | 1);
    mixed = (mixed + Math.imul(mixed ^ (mixed >>> 7), mixed | 61)) ^ mixed;
    return ((mixed ^ (mixed >>> 14)) >>> 0) % count;
  };
}

// ---------------------------------------------------------------
// Moves
// ---------------------------------------------------------------

/**
 * A move swaps two neighbors. It is one number: twice the cell of the left or upper one, plus 1
 * when the other is below it instead of to its right. Undefined when there is no such neighbor.
 */
export function cellsOf(move: number): [number, number] | undefined {
  if (!Number.isInteger(move) || move < 0 || move >= CELL_COUNT * 2) {
    return undefined;
  }
  const cell = Math.floor(move / 2);
  if (move % 2 === 0) {
    return columnOf(cell) < BOARD_SIZE - 1 ? [cell, cell + 1] : undefined;
  }
  return rowOf(cell) < BOARD_SIZE - 1 ? [cell, cell + BOARD_SIZE] : undefined;
}

function swapped(board: number[], [first, second]: [number, number]): number[] {
  const result = [...board];
  [result[first], result[second]] = [result[second], result[first]];
  return result;
}

/** Whether a move does something: it makes a match, or has a color bomb in it. */
export function isAllowed(board: number[], move: number): boolean {
  const cells = cellsOf(move);
  return cells !== undefined
    && (cells.some((cell) => board[cell] === COLOR_BOMB) || runsIn(swapped(board, cells)).length > 0);
}

export function allowedMoves(board: number[]): number[] {
  return Array.from({length: CELL_COUNT * 2}, (_, move) => move).filter((move) => isAllowed(board, move));
}

// ---------------------------------------------------------------
// Matches
// ---------------------------------------------------------------

/** Three or more gems of one color next to each other. */
interface Run {
  cells: number[];
  isRow: boolean;
}

/** Those in rows from the top, then those in columns from the left. */
function runsIn(board: number[]): Run[] {
  const runs: Run[] = [];
  for (const isRow of [true, false]) {
    for (let line = 0; line < BOARD_SIZE; line += 1) {
      let cells: number[] = [];
      for (let place = 0; place < BOARD_SIZE; place += 1) {
        const cell = isRow ? line * BOARD_SIZE + place : place * BOARD_SIZE + line;
        const color = colorOf(board[cell]);
        if (cells.length > 0 && color >= 0 && color === colorOf(board[cells[0]])) {
          cells.push(cell);
          continue;
        }
        if (cells.length >= 3) {
          runs.push({cells, isRow});
        }
        cells = [cell];
      }
      if (cells.length >= 3) {
        runs.push({cells, isRow});
      }
    }
  }
  return runs;
}

/** Runs that cross belong together. */
function groupsOf(runs: Run[]): Run[][] {
  let groups: Run[][] = [];
  for (const run of runs) {
    const crossing = groups.filter((group) => group.some(({cells}) => cells.some((cell) => run.cells.includes(cell))));
    groups = [...groups.filter((group) => !crossing.includes(group)), [...crossing.flat(), run]];
  }
  return groups;
}

/**
 * The special gem a match leaves behind, and where: at the gem that was moved, or else at the
 * crossing or in the middle.
 */
function specialFrom(group: Run[], board: number[], moved: readonly number[]): {cell: number; gem: number} | undefined {
  const rows = group.filter(({isRow}) => isRow).flatMap(({cells}) => cells);
  const columns = group.filter(({isRow}) => !isRow).flatMap(({cells}) => cells);
  const crossings = rows.filter((cell) => columns.includes(cell));
  const length = Math.max(...group.map(({cells}) => cells.length));
  const longest = group.filter(({cells}) => cells.length === length)
    // The first one, so it doesn't depend on how the group was put together.
    .reduce((best, run) => (best.isRow !== run.isRow ? (best.isRow ? best : run) : best.cells[0] <= run.cells[0] ? best : run));
  const color = colorOf(board[longest.cells[0]]);
  const movedCell = moved.find((cell) => rows.includes(cell) || columns.includes(cell));
  if (length >= 5) {
    return {cell: movedCell ?? longest.cells[Math.floor(length / 2)], gem: COLOR_BOMB};
  }
  if (crossings.length > 0) {
    return {cell: movedCell ?? Math.min(...crossings), gem: GEM.bomb * 8 + color};
  }
  if (length === 4) {
    return {
      cell: movedCell ?? longest.cells[2],
      gem: (longest.isRow ? GEM.clearsRow : GEM.clearsColumn) * 8 + color,
    };
  }
  return undefined;
}

function cellsWithColor(board: number[], color: number): number[] {
  return board.flatMap((gem, cell) => (colorOf(gem) === color ? [cell] : []));
}

/** The color there is most of; the lowest number of those that tie. */
function mostCommonColor(board: number[]): number {
  const counts = Array.from({length: COLOR_COUNT}, (_, color) => cellsWithColor(board, color).length);
  return counts.indexOf(Math.max(...counts));
}

/** What a gem takes with it when it is cleared. */
function blastOf(board: number[], cell: number): number[] {
  const all = Array.from({length: CELL_COUNT}, (_, other) => other);
  switch (actionOf(board[cell])) {
  case GEM.clearsRow:
    return all.filter((other) => rowOf(other) === rowOf(cell));
  case GEM.clearsColumn:
    return all.filter((other) => columnOf(other) === columnOf(cell));
  case GEM.bomb:
    return all.filter((other) => Math.abs(rowOf(other) - rowOf(cell)) <= 1 && Math.abs(columnOf(other) - columnOf(cell)) <= 1);
  case GEM.colorBomb:
    return cellsWithColor(board, mostCommonColor(board));
  default:
    return [];
  }
}

/** `cells`, and everything that special gems among them take along. `spent` ones do nothing more. */
function withBlasts(board: number[], cells: number[], spent: readonly number[] = []): Set<number> {
  const cleared = new Set(cells);
  // A Set also visits what is added on the way.
  for (const cell of cleared) {
    if (!spent.includes(cell)) {
      blastOf(board, cell).forEach((other) => cleared.add(other));
    }
  }
  return cleared;
}

// ---------------------------------------------------------------
// The game
// ---------------------------------------------------------------

/** A board without matches and with a move to make. */
function newBoard(random: Random): number[] {
  for (;;) {
    const board: number[] = [];
    for (let cell = 0; cell < CELL_COUNT; cell += 1) {
      const colors = Array.from({length: COLOR_COUNT}, (_, color) => color).filter((color) => (
        !(columnOf(cell) >= 2 && board[cell - 1] === color && board[cell - 2] === color)
        && !(rowOf(cell) >= 2 && board[cell - BOARD_SIZE] === color && board[cell - 2 * BOARD_SIZE] === color)
      ));
      board.push(colors[random(colors.length)]);
    }
    if (allowedMoves(board).length > 0) {
      return board;
    }
  }
}

/** The same gems in other places, without matches and with a move to make. */
function reshuffled(board: number[], random: Random): number[] {
  for (let attempt = 0; attempt < 100; attempt += 1) {
    const result = [...board];
    for (let cell = CELL_COUNT - 1; cell > 0; cell -= 1) {
      const other = random(cell + 1);
      [result[cell], result[other]] = [result[other], result[cell]];
    }
    if (runsIn(result).length === 0 && allowedMoves(result).length > 0) {
      return result;
    }
  }
  return newBoard(random);
}

/** One round of clearing gems. What falls into place after it can make the next one. */
export interface GemStep {
  cleared: number[];
  specials: Array<{cell: number; gem: number}>;
  points: number;
}

export class GemGame {
  board: number[];
  score = 0;
  /** The last move left none to make, so the gems were dealt again. */
  wasReshuffled = false;
  /** Only for new gems, so the first one that falls is the same for everyone, and so on. */
  private readonly refills: Random;
  private readonly shuffles: Random;

  constructor(seed: number, board?: number[]) {
    this.board = board ?? newBoard(randomFrom(seed));
    this.refills = randomFrom(seed ^ 0x9e3779b9);
    this.shuffles = randomFrom(seed ^ 0x51ed270b);
  }

  /** Makes a move and lets everything fall. Undefined, with nothing changed, when it isn't allowed. */
  play(move: number): GemStep[] | undefined {
    const moved = cellsOf(move);
    if (!moved || !isAllowed(this.board, move)) {
      return undefined;
    }
    this.board = swapped(this.board, moved);
    const steps: GemStep[] = [];
    let step = this.colorBombStep(moved) ?? this.matchStep(moved, 1);
    while (step) {
      steps.push(step);
      this.score += step.points;
      this.clearAndRefill(step);
      step = this.matchStep([], steps.length + 1);
    }
    this.wasReshuffled = allowedMoves(this.board).length === 0;
    if (this.wasReshuffled) {
      this.board = reshuffled(this.board, this.shuffles);
    }
    return steps;
  }

  /** A color bomb clears the color it was swapped with; two of them clear the whole board. */
  private colorBombStep(moved: [number, number]): GemStep | undefined {
    const bombs = moved.filter((cell) => this.board[cell] === COLOR_BOMB);
    if (bombs.length === 0) {
      return undefined;
    }
    const other = moved.find((cell) => !bombs.includes(cell));
    const targets = other === undefined
      ? this.board.map((_, cell) => cell)
      : [...bombs, ...cellsWithColor(this.board, colorOf(this.board[other]))];
    return this.stepOf(withBlasts(this.board, targets, bombs), [], 1);
  }

  private matchStep(moved: readonly number[], cascade: number): GemStep | undefined {
    const groups = groupsOf(runsIn(this.board));
    if (groups.length === 0) {
      return undefined;
    }
    const specials = groups.flatMap((group) => specialFrom(group, this.board, moved) ?? []);
    return this.stepOf(withBlasts(this.board, groups.flat().flatMap(({cells}) => cells)), specials, cascade);
  }

  private stepOf(cleared: Set<number>, specials: GemStep["specials"], cascade: number): GemStep {
    const inOrder = (first: number, second: number) => first - second;
    return {
      cleared: [...cleared].sort(inOrder),
      specials: specials.sort((first, second) => inOrder(first.cell, second.cell)),
      points: cleared.size * POINTS_PER_GEM * cascade,
    };
  }

  /** New gems come column by column from the left, and in a column from the bottom. */
  private clearAndRefill({cleared, specials}: GemStep): void {
    const left: Array<number | undefined> = [...this.board];
    cleared.forEach((cell) => { left[cell] = undefined; });
    specials.forEach(({cell, gem}) => { left[cell] = gem; });
    for (let column = 0; column < BOARD_SIZE; column += 1) {
      const gems: number[] = [];
      for (let row = BOARD_SIZE - 1; row >= 0; row -= 1) {
        const gem = left[row * BOARD_SIZE + column];
        if (gem !== undefined) {
          gems.push(gem);
        }
      }
      while (gems.length < BOARD_SIZE) {
        gems.push(this.refills(COLOR_COUNT));
      }
      gems.forEach((gem, height) => { this.board[(BOARD_SIZE - 1 - height) * BOARD_SIZE + column] = gem; });
    }
  }
}

/** The score of a whole game. Undefined when it isn't 20 moves that were all allowed. */
export function gemScoreOf(seed: number, moves: unknown): number | undefined {
  if (!Array.isArray(moves) || moves.length !== MOVES_PER_GAME) {
    return undefined;
  }
  const game = new GemGame(seed);
  return moves.every((move) => game.play(move) !== undefined) ? game.score : undefined;
}

// ---------------------------------------------------------------
// Wording
// ---------------------------------------------------------------

/** "Logan won Gem Blitz with 4,520 points". An unknown name is "". */
export function gemResultText(winnerNames: string[], score: number): string {
  const names = winnerNames.map(memberLabel);
  const points = `${score.toLocaleString("en-US")} points`;
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Gem Blitz with ${points}`
    : `${names[0]} won Gem Blitz with ${points}`;
}

/** What app versions from before Gem Blitz show. */
export function gemCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Gem Blitz. Update Yak Yak to play.`;
}
