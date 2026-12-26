/**
 * The rules and wording of Links: everyone in a chat gets the same 16 words of the day and sorts
 * them into four groups of four, with up to four mistakes. Playing it goes through games.ts, like
 * Trivia. The server judges every try, so the app never has the groups before someone is done.
 */
import {LinksGroup, PUZZLES} from "./linksPuzzles";
import {memberLabel} from "./systemMessages";

/** `kind` of a game of Links. */
export const LINKS_KIND = "links";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const LINKS_NAME = "Four of a Kind";
export const GROUP_SIZE = 4;
export const GROUP_COUNT = 4;
export const MAX_MISTAKES = 4;
const DAY_MS = 24 * 60 * 60 * 1000;

/** One try, as it is stored: Firestore has no lists in lists. */
export interface LinksGuess {
  words: string[];
}

/** "oneAway" when three of the four belong together. */
export type LinksMark = "correct" | "oneAway" | "wrong";

export type JudgedGuess = LinksGuess & {mark: LinksMark};

/** `level` is 0 for the easiest group (yellow), then green, blue and 3 for purple. */
export type FoundGroup = LinksGroup & {level: number};

/** How far someone is. Only for that person until they are done. */
export interface LinksBoard {
  /** All 16, in the same order for everyone. */
  words: string[];
  /** First try first. */
  guesses: JudgedGuess[];
  /** The groups they found, in the order they found them. */
  found: FoundGroup[];
  /** How long ago they started. It runs on while the app is closed. */
  seconds: number;
}

// ---------------------------------------------------------------
// The puzzle of the day
// ---------------------------------------------------------------

/**
 * A chat's puzzle of a day such as "2026-01-31". It goes through all of them before it gets one
 * again. Where it starts depends on the chat, so someone in two chats rarely gets the same
 * puzzle in both on one day and knows the answers in the second.
 */
export function puzzleFor(chatId: string, day: string): LinksGroup[] {
  let start = 0;
  for (let index = 0; index < chatId.length; index += 1) {
    start = (start * 31 + chatId.charCodeAt(index)) % PUZZLES.length;
  }
  return PUZZLES[(start + Date.parse(day) / DAY_MS) % PUZZLES.length];
}

// ---------------------------------------------------------------
// Playing
// ---------------------------------------------------------------

/** The level of the group each word of a try is in, such as "0010": one mistake, one word away. */
function patternOf({words}: LinksGuess, groups: LinksGroup[]): string {
  return words.map((word) => groups.findIndex((group) => group.words.includes(word))).join("");
}

/** What everyone may see of someone's tries once they are done themselves: colors, no words. */
export function patternsOf(guesses: LinksGuess[], groups: LinksGroup[]): string[] {
  return guesses.map((guess) => patternOf(guess, groups));
}

function markOf(pattern: string): LinksMark {
  const most = Math.max(...[...pattern].map((level) => pattern.split(level).length - 1));
  return most === GROUP_SIZE ? "correct" : most === GROUP_SIZE - 1 ? "oneAway" : "wrong";
}

export function linksBoardOf(words: string[], groups: LinksGroup[], guesses: LinksGuess[], seconds: number): LinksBoard {
  const patterns = patternsOf(guesses, groups);
  const judged = guesses.map((guess, index) => ({words: guess.words, mark: markOf(patterns[index])}));
  const found = patterns.filter((pattern) => markOf(pattern) === "correct").map((pattern) => {
    const level = Number(pattern[0]);
    return {level, ...groups[level]};
  });
  return {words, guesses: judged, found, seconds};
}

export function groupsFound(patterns: string[]): number {
  return patterns.filter((pattern) => markOf(pattern) === "correct").length;
}

/** Every group was found, or every mistake is made. */
export function isLinksDone(patterns: string[]): boolean {
  const found = groupsFound(patterns);
  return found === GROUP_COUNT || patterns.length - found >= MAX_MISTAKES;
}

/** Four different words that are still on the board. */
export function isLinksGuess(value: unknown, board: LinksBoard): value is string[] {
  const gone = board.found.flatMap((group) => group.words);
  return Array.isArray(value) && value.length === GROUP_SIZE && new Set(value).size === GROUP_SIZE
    && value.every((word) => board.words.includes(word) && !gone.includes(word));
}

/** Whether someone tried the same four before, in any order. That isn't another mistake. */
export function wasGuessed(words: string[], guesses: LinksGuess[]): boolean {
  return guesses.some((guess) => guess.words.every((word) => words.includes(word)));
}

/** Whole seconds since someone started, whatever the clock does. */
export function secondsSince(startedAt: number | undefined, now: number): number {
  return startedAt === undefined ? 0 : Math.max(0, Math.floor((now - startedAt) / 1000));
}

/**
 * Whoever found the most groups, then made the fewest mistakes, then was fastest. Several only
 * when all of that is the same, in the order they finished. Nobody when nobody found a group.
 * Keep the same as the winners in the apps.
 */
export function linksWinnersOf(playedIds: string[], patterns: Record<string, string[]>, seconds: Record<string, number>): string[] {
  const ranked = playedIds.filter((uid) => patterns[uid]).map((uid) => {
    const found = groupsFound(patterns[uid]);
    return {uid, found, mistakes: patterns[uid].length - found, seconds: seconds[uid] ?? 0};
  }).filter(({found}) => found > 0);
  const compare = (one: typeof ranked[number], other: typeof ranked[number]) => (
    other.found - one.found || one.mistakes - other.mistakes || one.seconds - other.seconds
  );
  const [best] = [...ranked].sort(compare);
  return ranked.filter((player) => compare(player, best) === 0).map(({uid}) => uid);
}

// ---------------------------------------------------------------
// Wording
// ---------------------------------------------------------------

/** "Logan won Four of a Kind with all 4 groups". An unknown name is "". */
export function linksResultText(winnerNames: string[], found: number): string {
  if (winnerNames.length === 0) {
    return "Nobody found a group in Four of a Kind";
  }
  const names = winnerNames.map(memberLabel);
  const groups = found === GROUP_COUNT ? `all ${GROUP_COUNT} groups` : `${found} of ${GROUP_COUNT} groups`;
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Four of a Kind with ${groups}`
    : `${names[0]} won Four of a Kind with ${groups}`;
}

/** What app versions from before Links show. */
export function linksCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Four of a Kind. Update Yak Yak to play.`;
}
