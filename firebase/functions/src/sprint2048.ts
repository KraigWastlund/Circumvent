/**
 * The rules and wording of 2048 Sprint: everyone in a chat plays the same game of 2048, with the
 * same new tiles in the same order, and has 3 minutes for it. Playing it goes through games.ts,
 * like Trivia.
 *
 * As in gemBlitz.ts, the apps play the game themselves and send only their moves. The server
 * plays them again here, and that score counts. So everything below, down to the order in which
 * random numbers are used, has to be the same as in the apps. firebase/tests/sprint2048.json has
 * examples that the tests of all of them use.
 */
import {randomFrom} from "./gemBlitz";
import {memberLabel} from "./systemMessages";

/** `kind` of a game of 2048 Sprint. */
export const SPRINT_KIND = "sprint2048";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const SPRINT_NAME = "2048 Sprint";
export const SPRINT_MS = 180_000;
export const SPRINT_SIZE = 4;
const CELL_COUNT = SPRINT_SIZE * SPRINT_SIZE;
/** The game is over after this many. Nobody swipes 11 times a second, so it only keeps a made-up game short. */
export const MAX_SPRINT_MOVES = 2000;
/** One new tile in this many is a 4; the others are a 2. */
const FOUR_IN = 10;

/** What a move is: the side the tiles slide to. */
export const SLIDE = {up: 0, right: 1, down: 2, left: 3} as const;

/** The cells of each row or column, beginning at the side the tiles slide to. */
function linesOf(move: number): number[][] {
  return Array.from({length: SPRINT_SIZE}, (_, line) => Array.from({length: SPRINT_SIZE}, (_, place) => {
    switch (move) {
    case SLIDE.up:
      return place * SPRINT_SIZE + line;
    case SLIDE.right:
      return line * SPRINT_SIZE + (SPRINT_SIZE - 1 - place);
    case SLIDE.down:
      return (SPRINT_SIZE - 1 - place) * SPRINT_SIZE + line;
    default:
      return line * SPRINT_SIZE + place;
    }
  }));
}

/** The board after a move, before the new tile. A tile that came from two doesn't merge again. */
function slid(board: readonly number[], move: number): {board: number[]; points: number} {
  const result = Array<number>(CELL_COUNT).fill(0);
  let points = 0;
  for (const cells of linesOf(move)) {
    const tiles = cells.map((cell) => board[cell]).filter((tile) => tile > 0);
    for (let from = 0, to = 0; from < tiles.length; from += 1, to += 1) {
      const merges = tiles[from] === tiles[from + 1];
      result[cells[to]] = merges ? tiles[from] * 2 : tiles[from];
      if (merges) {
        points += tiles[from] * 2;
        from += 1;
      }
    }
  }
  return {board: result, points};
}

/** Whether a move does something: a tile slides or merges. */
export function canSlide(board: readonly number[], move: number): boolean {
  return Number.isInteger(move) && move >= 0 && move < 4 && slid(board, move).board.some((tile, cell) => tile !== board[cell]);
}

export class SprintGame {
  /** 16 tiles, row by row from the top left. 0 is an empty place. */
  board: number[];
  score = 0;
  moveCount = 0;
  private readonly random: (count: number) => number;

  constructor(seed: number, board?: number[]) {
    this.random = randomFrom(seed);
    this.board = board ?? Array<number>(CELL_COUNT).fill(0);
    if (!board) {
      this.addTile();
      this.addTile();
    }
  }

  get isOver(): boolean {
    return this.moveCount >= MAX_SPRINT_MOVES || !Object.values(SLIDE).some((move) => canSlide(this.board, move));
  }

  get topTile(): number {
    return Math.max(...this.board);
  }

  /** Makes a move and adds the new tile. False, with nothing changed, when it does nothing or the game is over. */
  play(move: number): boolean {
    if (this.moveCount >= MAX_SPRINT_MOVES || !canSlide(this.board, move)) {
      return false;
    }
    const {board, points} = slid(this.board, move);
    this.board = board;
    this.score += points;
    this.moveCount += 1;
    this.addTile();
    return true;
  }

  /**
   * Always takes two random numbers, first for the place and then for the tile. So the tenth new
   * tile, for one, is the same for everyone, whatever they played.
   */
  private addTile(): void {
    const empty = this.board.flatMap((tile, cell) => (tile === 0 ? [cell] : []));
    const cell = empty[this.random(empty.length)];
    this.board[cell] = this.random(FOUR_IN) === 0 ? 4 : 2;
  }
}

/** What someone reached, as the server counts it. */
export interface Sprint {
  score: number;
  topTile: number;
}

/**
 * What a whole game comes to. Undefined when a move in it did nothing. It doesn't have to go on
 * until no move is left: time can be up before that, even before the first move.
 */
export function sprintOf(seed: number, moves: unknown): Sprint | undefined {
  if (!Array.isArray(moves) || moves.length > MAX_SPRINT_MOVES) {
    return undefined;
  }
  const game = new SprintGame(seed);
  return moves.every((move) => game.play(move)) ? {score: game.score, topTile: game.topTile} : undefined;
}

/** How much of the 3 minutes someone has left. They run on while the app is closed. */
export function sprintMsLeft(startedAt: number, now: number): number {
  return Math.min(SPRINT_MS, Math.max(0, startedAt + SPRINT_MS - now));
}

// ---------------------------------------------------------------
// Wording
// ---------------------------------------------------------------

/** "Logan won 2048 Sprint with 4,520 points". An unknown name is "". */
export function sprintResultText(winnerNames: string[], score: number): string {
  const names = winnerNames.map(memberLabel);
  const points = `${score.toLocaleString("en-US")} points`;
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at 2048 Sprint with ${points}`
    : `${names[0]} won 2048 Sprint with ${points}`;
}

/** What app versions from before 2048 Sprint show. */
export function sprintCardText(starterName: string): string {
  return `${memberLabel(starterName)} started 2048 Sprint. Update Yak Yak to play.`;
}
