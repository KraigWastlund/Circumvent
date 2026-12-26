/**
 * The rules and wording of Sudoku Mini: everyone in a chat gets the same Sudoku of the day, with
 * 6 rows and 6 columns, and the fastest wins. Playing it goes through games.ts, like Trivia.
 *
 * The app sends the full board, and it is checked here. The time is the server's own. A Sudoku has
 * only one solution, so the app can work it out: that is how it marks wrong digits and gives
 * hints. Their number therefore comes from the app.
 */
import {randomFrom} from "./gemBlitz";
import {memberLabel} from "./systemMessages";

/** `kind` of a game of Sudoku Mini. */
export const SUDOKU_KIND = "sudokuMini";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const SUDOKU_NAME = "Mini Sudoku";
export const SUDOKU_SIZE = 6;
const BOX_ROWS = 2;
const BOX_COLUMNS = 3;
const CELL_COUNT = SUDOKU_SIZE * SUDOKU_SIZE;
/** How many digits are there from the start. Few enough to need thought, enough for one to three minutes. */
export const GIVEN_COUNT = 14;
/** Each wrong digit and each hint adds this to someone's time. Keep the same as in the apps. */
export const PENALTY_SECONDS = 10;
/** Far more than anyone makes, so it only refuses nonsense. */
const MAX_MISTAKES = 10_000;

/** Both are the 36 cells row by row, as digits. In `puzzle` an empty cell is 0. */
export interface Sudoku {
  puzzle: string;
  solution: string;
}

// ---------------------------------------------------------------
// The puzzle of the day
// ---------------------------------------------------------------

/** Every row, column and box of 2 rows by 3 columns. */
const UNITS: number[][] = Array.from({length: SUDOKU_SIZE}, (_, unit) => {
  const boxRow = Math.floor(unit / BOX_ROWS) * BOX_ROWS;
  const boxColumn = (unit % BOX_ROWS) * BOX_COLUMNS;
  const places = Array.from({length: SUDOKU_SIZE}, (_each, place) => place);
  return [
    places.map((place) => unit * SUDOKU_SIZE + place),
    places.map((place) => place * SUDOKU_SIZE + unit),
    places.map((place) => (boxRow + Math.floor(place / BOX_COLUMNS)) * SUDOKU_SIZE + boxColumn + (place % BOX_COLUMNS)),
  ];
}).flat();

/** The digits that can still go in a cell. */
function candidates(cells: readonly number[], cell: number): number[] {
  const taken = new Set(UNITS.filter((unit) => unit.includes(cell)).flatMap((unit) => unit.map((each) => cells[each])));
  return Array.from({length: SUDOKU_SIZE}, (_, index) => index + 1).filter((digit) => !taken.has(digit));
}

function shuffledWith<T>(items: readonly T[], random: (count: number) => number): T[] {
  const result = [...items];
  for (let index = result.length - 1; index > 0; index -= 1) {
    const other = random(index + 1);
    [result[index], result[other]] = [result[other], result[index]];
  }
  return result;
}

/** Fills the cells from the first empty one on, in a random way. False when that can't be done. */
function fill(cells: number[], random: (count: number) => number): boolean {
  const cell = cells.indexOf(0);
  if (cell < 0) {
    return true;
  }
  for (const digit of shuffledWith(candidates(cells, cell), random)) {
    cells[cell] = digit;
    if (fill(cells, random)) {
      return true;
    }
  }
  cells[cell] = 0;
  return false;
}

/**
 * Whether someone gets to the end without ever guessing: there is always a cell with only one
 * digit left, or a digit with only one cell left in a row, column or box. Then there is also
 * only one solution.
 */
export function isSolvableStepByStep(puzzle: readonly number[]): boolean {
  const cells = [...puzzle];
  for (let left = cells.filter((digit) => digit === 0).length; left > 0; left -= 1) {
    const options = cells.map((digit, cell) => (digit === 0 ? candidates(cells, cell) : []));
    let cell = options.findIndex((digits) => digits.length === 1);
    let digit = options[cell]?.[0];
    for (const unit of cell < 0 ? UNITS : []) {
      for (let each = 1; each <= SUDOKU_SIZE; each += 1) {
        const places = unit.filter((place) => options[place].includes(each));
        if (places.length === 1) {
          [cell] = places;
          digit = each;
        }
      }
    }
    if (cell < 0) {
      return false;
    }
    cells[cell] = digit;
  }
  return true;
}

/** The same Sudoku for the same seed. */
export function newSudoku(seed: number): Sudoku {
  const random = randomFrom(seed);
  const solution = Array<number>(CELL_COUNT).fill(0);
  fill(solution, random);
  const puzzle = [...solution];
  let given = CELL_COUNT;
  for (const cell of shuffledWith(solution.map((_, index) => index), random)) {
    if (given === GIVEN_COUNT) {
      break;
    }
    puzzle[cell] = 0;
    if (isSolvableStepByStep(puzzle)) {
      given -= 1;
    } else {
      puzzle[cell] = solution[cell];
    }
  }
  return {puzzle: puzzle.join(""), solution: solution.join("")};
}

// ---------------------------------------------------------------
// Playing
// ---------------------------------------------------------------

/** What someone needed for the whole board. */
export interface SudokuSolve {
  /** Their time with the penalties. */
  seconds: number;
  mistakes: number;
  hints: number;
}

function isCount(value: unknown, most: number): value is number {
  return Number.isInteger(value) && (value as number) >= 0 && (value as number) <= most;
}

/** Undefined when the board isn't the solution, or the counts make no sense. `elapsed` is in seconds. */
export function sudokuSolveOf(
  {puzzle, solution}: Sudoku,
  {board, mistakes, hints}: Record<string, unknown>,
  elapsed: number,
): SudokuSolve | undefined {
  const emptyCount = [...puzzle].filter((digit) => digit === "0").length;
  if (board !== solution || !isCount(mistakes, MAX_MISTAKES) || !isCount(hints, emptyCount)) {
    return undefined;
  }
  return {seconds: elapsed + PENALTY_SECONDS * (mistakes + hints), mistakes, hints};
}

/** The fastest, several only when they needed the same whole seconds. Keep the same as in the apps. */
export function sudokuWinnersOf(playedIds: string[], seconds: Record<string, number>): string[] {
  const solved = playedIds.filter((uid) => typeof seconds[uid] === "number");
  const best = Math.min(...solved.map((uid) => seconds[uid]));
  return solved.filter((uid) => seconds[uid] === best);
}

// ---------------------------------------------------------------
// Wording
// ---------------------------------------------------------------

/** "1:05", or "2:00:09" from an hour on. */
export function timeText(seconds: number): string {
  const two = (value: number) => String(value).padStart(2, "0");
  const minutes = Math.floor(seconds / 60);
  return minutes < 60
    ? `${minutes}:${two(seconds % 60)}`
    : `${Math.floor(minutes / 60)}:${two(minutes % 60)}:${two(seconds % 60)}`;
}

/** "Logan won Mini Sudoku in 1:05". An unknown name is "". */
export function sudokuResultText(winnerNames: string[], seconds: number): string {
  const names = winnerNames.map(memberLabel);
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Mini Sudoku in ${timeText(seconds)}`
    : `${names[0]} won Mini Sudoku in ${timeText(seconds)}`;
}

/** What app versions from before Sudoku Mini show. */
export function sudokuCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Mini Sudoku. Update Yak Yak to play.`;
}
