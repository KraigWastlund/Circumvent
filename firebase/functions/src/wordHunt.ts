/**
 * The rules and wording of Word Hunt: everyone in a chat gets the same grid of 4 by 4 letters and
 * 90 seconds to find words in it. Playing it goes through games.ts, like Trivia.
 *
 * The apps judge each word themselves, with the same dictionary, and send the words at the end.
 * Only the words the server finds in the grid as well count. The rules are also in the apps
 * (WordHunt.kt); firebase/tests/wordHunt.json has examples that the tests of all of them use.
 */
import {existsSync, readFileSync} from "node:fs";
import {join} from "node:path";
import {memberLabel} from "./systemMessages";

/** `kind` of a game of Word Hunt. */
export const WORD_HUNT_KIND = "wordHunt";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const WORD_HUNT_NAME = "Word Hunt";
export const HUNT_MS = 90_000;
export const GRID_SIZE = 4;
const TILE_COUNT = GRID_SIZE * GRID_SIZE;
export const MIN_WORD_LENGTH = 3;
/** The points of words of 3, 4, 5, 6 and 7 letters, and of all longer ones. A Qu tile is two letters. */
const POINTS = [100, 400, 800, 1400, 1800, 2200];
/** More than any grid has. */
const MAX_WORDS_SENT = 5000;

/** How often each tile comes up. Vowels and common consonants most, so there is a lot to find. */
const TILE_WEIGHTS: Record<string, number> = {
  a: 85, b: 20, c: 32, d: 38, e: 115, f: 16, g: 25, h: 28, i: 75, j: 3, k: 13, l: 52, m: 28, n: 60,
  o: 68, p: 28, qu: 4, r: 65, s: 62, t: 66, u: 34, v: 11, w: 15, x: 4, y: 20, z: 4,
};
/** What a grid needs at least: this many words, and one of this many letters. */
export const ENOUGH_WORDS = 120;
export const LONG_WORD = 6;
/** Most tries at such a grid. About one in three is good, so it practically never comes to this. */
const MAX_TRIES = 60;

// ---------------------------------------------------------------
// Words
// ---------------------------------------------------------------

let loadedWords: string[] | undefined;

/** Read when first needed, because most functions never do. */
function dictionary(): string[] {
  if (!loadedWords) {
    // Compiled code is in lib, and in lib-test/src for the tests.
    const paths = ["..", "../.."].map((folder) => join(__dirname, folder, "words/wordHunt.txt"));
    loadedWords = readFileSync(paths.find(existsSync) ?? paths[0], "utf8").trim().split("\n");
  }
  return loadedWords;
}

/** Whether a word in lowercase is in the dictionary, which is sorted. */
export function isDictionaryWord(word: string): boolean {
  const words = dictionary();
  let [low, high] = [0, words.length];
  while (low < high) {
    const middle = (low + high) >> 1;
    if (words[middle] < word) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return words[low] === word;
}

/** For each tile, the ones next to it: across, down and diagonally. */
const NEIGHBORS = Array.from({length: TILE_COUNT}, (_, tile) => (
  Array.from({length: TILE_COUNT}, (_, other) => other).filter((other) => (
    other !== tile
    && Math.abs(Math.floor(other / GRID_SIZE) - Math.floor(tile / GRID_SIZE)) <= 1
    && Math.abs(other % GRID_SIZE - tile % GRID_SIZE) <= 1
  ))
));

/** Whether a word goes from tile to neighboring tile, using none twice. */
export function isInGrid(word: string, grid: string[]): boolean {
  const goesOn = (tile: number, at: number, used: number): boolean => {
    if (used & (1 << tile) || !word.startsWith(grid[tile], at)) {
      return false;
    }
    const next = at + grid[tile].length;
    return next === word.length || NEIGHBORS[tile].some((other) => goesOn(other, next, used | (1 << tile)));
  };
  return word.length > 0 && grid.some((_, tile) => goesOn(tile, 0, 0));
}

function lettersOf(text: string): number {
  let letters = 0;
  for (let index = 0; index < text.length; index += 1) {
    letters |= 1 << (text.charCodeAt(index) - 97);
  }
  return letters;
}

/** Every word there is in a grid. */
export function wordsIn(grid: string[]): string[] {
  const letters = lettersOf(grid.join(""));
  // Checking the letters first leaves out nearly all words at once.
  return dictionary().filter((word) => (lettersOf(word) & ~letters) === 0 && isInGrid(word, grid));
}

// ---------------------------------------------------------------
// The grid
// ---------------------------------------------------------------

/** 16 tiles, row by row from the top left: a lowercase letter each, or "qu". */
function randomGrid(random: () => number): string[] {
  const tiles = Object.entries(TILE_WEIGHTS);
  const total = tiles.reduce((sum, [, weight]) => sum + weight, 0);
  return Array.from({length: TILE_COUNT}, () => {
    let left = random() * total;
    return tiles.find(([, weight]) => (left -= weight) < 0)?.[0] ?? "e";
  });
}

/** A grid with plenty to find. */
export function newGrid(random: () => number): string[] {
  let best: {grid: string[]; count: number} | undefined;
  for (let turn = 0; turn < MAX_TRIES; turn += 1) {
    const grid = randomGrid(random);
    const words = wordsIn(grid);
    if (words.length >= ENOUGH_WORDS && words.some((word) => word.length >= LONG_WORD)) {
      return grid;
    }
    if (!best || words.length > best.count) {
      best = {grid, count: words.length};
    }
  }
  return best!.grid;
}

// ---------------------------------------------------------------
// Playing
// ---------------------------------------------------------------

export function pointsFor(word: string): number {
  return word.length < MIN_WORD_LENGTH ? 0 : POINTS[Math.min(word.length - MIN_WORD_LENGTH, POINTS.length - 1)];
}

/** What someone found, as the server counts it. */
export interface Hunt {
  /** In the order they were found. */
  words: string[];
  score: number;
  /** The longest, and of those the first one found. Undefined without any words. */
  bestWord?: string;
}

/** Leaves out what isn't a word in the grid, and words that were sent twice. Undefined when it isn't a list of words. */
export function huntOf(grid: string[], sent: unknown): Hunt | undefined {
  if (!Array.isArray(sent) || sent.length > MAX_WORDS_SENT || !sent.every((word) => typeof word === "string")) {
    return undefined;
  }
  const real = new Set(wordsIn(grid));
  const words = [...new Set<string>(sent)].filter((word) => real.has(word));
  return {
    words,
    score: words.reduce((sum, word) => sum + pointsFor(word), 0),
    bestWord: words.reduce<string | undefined>((best, word) => (best && best.length >= word.length ? best : word), undefined),
  };
}

/** How much of the 90 seconds someone has left. They run on while the app is closed. */
export function huntMsLeft(startedAt: number, now: number): number {
  return Math.min(HUNT_MS, Math.max(0, startedAt + HUNT_MS - now));
}

// ---------------------------------------------------------------
// Wording
// ---------------------------------------------------------------

/** "Logan won Word Hunt with 4,200 points". An unknown name is "". */
export function huntResultText(winnerNames: string[], score: number): string {
  const names = winnerNames.map(memberLabel);
  const points = `${score.toLocaleString("en-US")} points`;
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Word Hunt with ${points}`
    : `${names[0]} won Word Hunt with ${points}`;
}

/** What app versions from before Word Hunt show. */
export function huntCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Word Hunt. Update Yak Yak to play.`;
}
