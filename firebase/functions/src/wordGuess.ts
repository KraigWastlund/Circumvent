/**
 * The rules and wording of Word Guess: everyone in a chat guesses the same secret word of five
 * letters, in up to six tries. Playing it goes through games.ts, like Trivia.
 *
 * A guess is judged with one character for each letter: "c" for the correct spot, "p" for present
 * in another spot and "a" for absent. So "cpaaa" is one green tile, one yellow and three gray.
 */
import {memberLabel} from "./systemMessages";
import {ANSWERS, OTHER_GUESSES} from "./wordGuessWords";

/** `kind` of a game of Word Guess. */
export const WORD_GUESS_KIND = "wordGuess";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const WORD_GUESS_NAME = "Daily Word";
export const WORD_LENGTH = 5;
export const MAX_GUESSES = 6;
const SOLVED = "c".repeat(WORD_LENGTH);

const dictionary = new Set([...ANSWERS, ...OTHER_GUESSES]);

/** How far someone is. Only for that person until they are done: it says what the word is like. */
export interface WordBoard {
  /** In lowercase, first guess first. */
  guesses: string[];
  /** What each guess was judged. */
  marks: string[];
}

/** Whether something is written like a guess; it may still not be a word. */
export function isGuess(value: unknown): value is string {
  return typeof value === "string" && /^[a-z]{5}$/.test(value);
}

export function isWord(guess: string): boolean {
  return dictionary.has(guess);
}

/**
 * Judges a guess. A letter that is guessed more often than it is in the word is only marked as
 * often as it is there: in the correct spots first, then from the left.
 */
export function marksFor(guess: string, word: string): string {
  const marks = Array<string>(WORD_LENGTH).fill("a");
  const left: string[] = [];
  for (let index = 0; index < WORD_LENGTH; index += 1) {
    if (guess[index] === word[index]) {
      marks[index] = "c";
    } else {
      left.push(word[index]);
    }
  }
  for (let index = 0; index < WORD_LENGTH; index += 1) {
    const found = marks[index] === "c" ? -1 : left.indexOf(guess[index]);
    if (found >= 0) {
      marks[index] = "p";
      left.splice(found, 1);
    }
  }
  return marks.join("");
}

export function boardOf(guesses: string[], word: string): WordBoard {
  return {guesses, marks: guesses.map((guess) => marksFor(guess, word))};
}

export function isSolved(marks: string[]): boolean {
  return marks[marks.length - 1] === SOLVED;
}

/** Nothing is left to guess: the word was found, or every try is used. */
export function isDone(marks: string[]): boolean {
  return isSolved(marks) || marks.length >= MAX_GUESSES;
}

/**
 * Everyone who found the word in the fewest guesses, in the order they finished. Nobody when
 * nobody found it. Keep the same as WordGuess.winners in the iOS app.
 */
export function wordWinnersOf(playedIds: string[], patterns: Record<string, string[]>): string[] {
  const solved = playedIds.filter((uid) => isSolved(patterns[uid] ?? []));
  const best = Math.min(...solved.map((uid) => patterns[uid].length));
  return solved.filter((uid) => patterns[uid].length === best);
}

/** "Logan won Daily Word in 3 guesses". An unknown name is "". */
export function wordResultText(winnerNames: string[], guessCount: number): string {
  if (winnerNames.length === 0) {
    return "Nobody found the word in Daily Word";
  }
  const names = winnerNames.map(memberLabel);
  const count = guessCount === 1 ? "1 guess" : `${guessCount} guesses`;
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Daily Word with ${count}`
    : `${names[0]} won Daily Word in ${count}`;
}

/** What app versions from before Word Guess show. */
export function wordCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Daily Word. Update Yak Yak to play.`;
}
