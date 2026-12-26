/**
 * Pure logic for games in a chat. In Trivia everyone in the chat can answer the same 10
 * questions; in Word Guess they all look for the same word (see wordGuess.ts); in Gem Blitz they
 * all get the same board (see gemBlitz.ts); in Word Hunt the same letters (see wordHunt.ts); in
 * Links the same words to sort into groups (see links.ts); in 2048 Sprint the same tiles (see
 * sprint2048.ts); in Sudoku Mini the same Sudoku (see sudokuMini.ts). Each plays in their own time
 * within a day. Word Bomb and Quick Draw are the exceptions: everyone plays at once (see wordBomb.ts
 * and wordBombPlay.ts, and quickDraw.ts and quickDrawGame.ts), so only starting and ending them is
 * here. The app can't write any of it, so nobody can see an answer before playing or
 * change a score. Firestore access is injected, as in groupInvites.ts; index.ts wires it to the
 * Admin SDK.
 *
 * What each document holds, and who can read it, is in firestore.rules. The requests, replies
 * and refusals the app relies on are in firebase/tests/gameContract.json, which tests both sides.
 */
import {HttpsError} from "firebase-functions/https";
import {
  GEM_BLITZ_KIND,
  GEM_BLITZ_NAME,
  gemCardText,
  gemResultText,
  gemScoreOf,
  SEED_LIMIT,
} from "./gemBlitz";
import {MAX_GROUP_MEMBERS, memberIdsOf, parseChatId, trimmed} from "./groupInvites";
import {
  groupsFound,
  isLinksDone,
  isLinksGuess,
  LINKS_KIND,
  LINKS_NAME,
  linksBoardOf,
  linksCardText,
  linksResultText,
  linksWinnersOf,
  patternsOf,
  puzzleFor,
  secondsSince,
  wasGuessed,
  type JudgedGuess,
  type LinksBoard,
  type LinksGuess,
} from "./links";
import type {LinksGroup} from "./linksPuzzles";
import {
  applyRateLimit,
  isValidDocId,
  requestObject,
  requireAuthUid,
  type CallableRequestLike,
  type RateLimitState,
} from "./members";
import {mutedUids, stringList} from "./push";
import {drawCardText, drawResultText, drawWinnersOf, QUICK_DRAW_KIND, QUICK_DRAW_NAME} from "./quickDraw";
import {DEFAULT_PACK, type PackId} from "./quickDrawWords";
import {
  SPRINT_KIND,
  SPRINT_NAME,
  sprintCardText,
  sprintMsLeft,
  sprintOf,
  sprintResultText,
  type Sprint,
} from "./sprint2048";
import {
  newSudoku,
  SUDOKU_KIND,
  SUDOKU_NAME,
  sudokuCardText,
  sudokuResultText,
  sudokuSolveOf,
  sudokuWinnersOf,
  type Sudoku,
  type SudokuSolve,
} from "./sudokuMini";
import {memberLabel} from "./systemMessages";
import {bombCardText, isLive, newBomb, WORD_BOMB_KIND, WORD_BOMB_NAME, type Bomb} from "./wordBomb";
import {
  boardOf,
  isDone,
  isGuess,
  isWord,
  WORD_GUESS_KIND,
  WORD_GUESS_NAME,
  wordCardText,
  wordResultText,
  wordWinnersOf,
  type WordBoard,
} from "./wordGuess";
import {ANSWERS} from "./wordGuessWords";
import {
  huntCardText,
  huntMsLeft,
  huntOf,
  huntResultText,
  newGrid,
  WORD_HUNT_KIND,
  WORD_HUNT_NAME,
  type Hunt,
} from "./wordHunt";

type Data = Record<string, unknown>;

export const GAME_KIND = "trivia";
/** The chat list preview of a game card, and the title of a result in a 1:1 chat. */
export const GAME_NAME = "Trivia";
/** Room for a whole chat. A game only fills up when people leave after joining and others come. */
export const MAX_PLAYERS = MAX_GROUP_MEMBERS;
export const QUESTIONS_PER_GAME = 10;
/** How hard a question can be, in the order a game asks them. */
const DIFFICULTIES = ["easy", "medium", "hard"] as const;
/** How many questions of each difficulty a game of a level has: QUESTIONS_PER_GAME in all. */
const LEVELS = {
  easy: {easy: 10, medium: 0, hard: 0},
  medium: {easy: 0, medium: 10, hard: 0},
  hard: {easy: 0, medium: 0, hard: 10},
  mixed: {easy: 3, medium: 4, hard: 3},
};
const CHOICES_PER_QUESTION = 4;
export const GAME_LENGTH_MS = 24 * 60 * 60 * 1000;
/** A chat gets one game each of every kind but Trivia and Quick Draw a day. The day is the same for everyone, wherever they are. */
export const GAME_TIME_ZONE = "America/Denver";
export const START_RATE_LIMIT = 10;
export const START_RATE_WINDOW_MS = 60 * 60 * 1000;

/** The kinds a chat gets one of a day, whose latest game is all that is kept of them. */
export type DailyKind = typeof GEM_BLITZ_KIND | typeof WORD_HUNT_KIND | typeof LINKS_KIND | typeof SPRINT_KIND
  | typeof SUDOKU_KIND;
/** The kinds with Play Again. The others are played once a day. */
const REMATCH_KINDS: readonly unknown[] = [GAME_KIND, GEM_BLITZ_KIND, WORD_HUNT_KIND, SPRINT_KIND, WORD_BOMB_KIND, QUICK_DRAW_KIND];
/** Far more than a chat plays in a row. */
const MAX_REMATCHES_READ = 20;
/** The kinds that end with a result to tell people about. In Word Bomb everyone sees each round end. */
export type ScoredKind = typeof GAME_KIND | typeof WORD_GUESS_KIND | typeof QUICK_DRAW_KIND | DailyKind;
export type GameKind = ScoredKind | typeof WORD_BOMB_KIND;
/** The kinds whose latest game in a chat is kept. */
export type LatestKind = DailyKind | typeof WORD_BOMB_KIND | typeof QUICK_DRAW_KIND;
export type Difficulty = typeof DIFFICULTIES[number];
export type GameLevel = keyof typeof LEVELS;
/** Question IDs of each difficulty: those in use (config/trivia), or those a chat has had (triviaHistory). */
export type QuestionLists = Record<Difficulty, string[]>;

export interface Question {
  text: string;
  choices: string[];
  /** Position of the right choice. */
  answer: number;
}

/** What someone gets once they have played. `score` and `picks` never change after that. */
export interface GameResult {
  score: number;
  picks: number[];
  questions: Question[];
  /** Everyone's so far. */
  scores: Record<string, number>;
  finished: boolean;
}

/** What someone gets once they have found the word or used every guess. */
export interface WordResult extends WordBoard {
  word: string;
  /** The marks of everyone who is done so far. Nobody's guesses but one's own are in here. */
  patterns: Record<string, string[]>;
  finished: boolean;
}

/** How a game of Word Guess stands for one person. The board is the whole one every time. */
export type WordState = {board: WordBoard} | {result: WordResult};

/** What someone gets once they have used every move of Gem Blitz. The score never changes after that. */
export interface GemResult {
  score: number;
  /** Everyone's so far. */
  scores: Record<string, number>;
  finished: boolean;
}

/** What someone gets once their time at Word Hunt is up. */
export interface HuntResult {
  score: number;
  /** One's own words that counted, in the order they were found. */
  words: string[];
  grid: string[];
  /** Everyone's so far. */
  scores: Record<string, number>;
  /** The longest word of everyone so far who found one. Nobody's other words are in here. */
  bestWords: Record<string, string>;
  finished: boolean;
}

/** What someone gets once they have found every group of Links or made every mistake. */
export interface LinksResult {
  /** All four, easiest first. */
  groups: LinksGroup[];
  /** One's own. Nobody else's are in here. */
  guesses: JudgedGuess[];
  /** The colors of each try of everyone who is done so far. */
  patterns: Record<string, string[]>;
  /** How long each of them took. */
  seconds: Record<string, number>;
  finished: boolean;
}

/** What someone gets once no move is left in their 2048 Sprint, or their time is up. */
export interface SprintResult {
  score: number;
  /** Everyone's so far. */
  scores: Record<string, number>;
  /** The highest tile of everyone so far. */
  topTiles: Record<string, number>;
  finished: boolean;
}

/** What someone gets once they have solved the Sudoku. */
export interface SudokuResult extends Sudoku {
  /** The time of everyone so far, with their penalties. */
  seconds: Record<string, number>;
  /** How many wrong digits each of them entered. */
  mistakes: Record<string, number>;
  hints: Record<string, number>;
  finished: boolean;
}

/** What submitGame can reply with. */
export type SubmitResult = GameResult | GemResult | HuntResult | SprintResult | SudokuResult;

/** How a game of Links stands for one person. The board is the whole one every time. */
export type LinksState = {board: LinksBoard} | {result: LinksResult};

/** Which game of a kind but Trivia a chat has on a day, such as "2026-01-31". */
export interface DailyGame {
  day: string;
  gameId: string;
}

/**
 * `already` is only there when the chat had its one game of that kind today, or is playing Word
 * Bomb right now: `gameId` is that game, not a new one.
 */
export interface StartReply {
  gameId: string;
  /** "played" when the caller is done with it or it has ended, "started" while they can still play. */
  already?: "started" | "played";
}

/** Who to tell that a game ended, and what the message is worked out from. */
export interface GameEnding {
  kind: ScoredKind;
  chatId: string;
  gameId: string;
  title: string;
  recipients: string[];
  /** Empty when nobody found the word, or a group. */
  winners: string[];
  /** Right answers, points or groups of the winners, or how many guesses or seconds they needed. */
  score: number;
}

// ---------------------------------------------------------------
// Refusals
// ---------------------------------------------------------------

/** The app tells these apart by the code in the error's details. */
const REFUSALS = {
  full: "This game is full.",
  ended: "This game has ended.",
  deleted: "This game was deleted.",
  notReady: "Games aren't ready yet.",
  nobodyToPlay: "There's nobody else in this chat to play with.",
  // Doesn't say that someone blocked someone.
  unavailable: "Games aren't available in this chat right now.",
  notJoined: "Tap Play first to take a place in this game.",
  notAWord: "That's not in the word list.",
  needsPlayers: "At least two people need to have the game open.",
  notHost: "Only the host can start the game.",
} as const;

export type RefusalReason = keyof typeof REFUSALS;

export function refusal(reason: RefusalReason): HttpsError {
  return new HttpsError("failed-precondition", REFUSALS[reason], {reason});
}

// ---------------------------------------------------------------
// Rules of the game
// ---------------------------------------------------------------

export function shuffled<T>(items: readonly T[], random: () => number): T[] {
  const result = [...items];
  for (let index = result.length - 1; index > 0; index -= 1) {
    const other = Math.floor(random() * (index + 1));
    [result[index], result[other]] = [result[other], result[index]];
  }
  return result;
}

/**
 * `count` questions of one difficulty for a chat's next game: ones it hasn't had, then the ones
 * it had longest ago. `history` is what the chat has had, oldest first, and the returned one is
 * ready to store. Undefined when there are too few questions.
 */
export function pickQuestions(
  bank: string[],
  history: string[],
  count: number,
  random: () => number,
): {ids: string[]; history: string[]} | undefined {
  if (bank.length < count) {
    return undefined;
  }
  const had = history.filter((id) => bank.includes(id));
  const unused = shuffled(bank.filter((id) => !had.includes(id)), random).slice(0, count);
  const again = had.slice(0, count - unused.length);
  const ids = [...unused, ...again];
  return {ids, history: [...had.slice(again.length), ...ids]};
}

/**
 * The questions for a chat's next game of a level, with the histories that changed. Undefined
 * when there are too few of a difficulty it needs.
 */
function pickForLevel(
  level: GameLevel,
  bank: QuestionLists,
  history: QuestionLists,
  random: () => number,
): {ids: string[]; history: Partial<QuestionLists>} | undefined {
  const ids: string[] = [];
  const changed: Partial<QuestionLists> = {};
  for (const difficulty of DIFFICULTIES) {
    const count = LEVELS[level][difficulty];
    if (count === 0) {
      continue;
    }
    const picked = pickQuestions(bank[difficulty], history[difficulty], count, random);
    if (!picked) {
      return undefined;
    }
    ids.push(...picked.ids);
    changed[difficulty] = picked.history;
  }
  return {ids, history: changed};
}

/** From config/trivia or triviaHistory. */
export function questionLists(data: Data | undefined): QuestionLists {
  return {easy: stringList(data?.easy), medium: stringList(data?.medium), hard: stringList(data?.hard)};
}

function isLevel(value: unknown): value is GameLevel {
  return typeof value === "string" && Object.hasOwn(LEVELS, value);
}

export function parseQuestion(data: Data | undefined): Question | undefined {
  const {text, choices, answer} = data ?? {};
  if (typeof text !== "string" || !Array.isArray(choices) || choices.length !== CHOICES_PER_QUESTION
    || !choices.every((choice) => typeof choice === "string") || !isPick(answer)) {
    return undefined;
  }
  return {text, choices, answer};
}

export function withShuffledChoices(question: Question, random: () => number): Question {
  const order = shuffled(question.choices.map((_, index) => index), random);
  return {
    text: question.text,
    choices: order.map((index) => question.choices[index]),
    answer: order.indexOf(question.answer),
  };
}

/** The day it is for games there is one of a day, such as "2026-01-31". */
export function gameDay(at: Date): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone: GAME_TIME_ZONE, year: "numeric", month: "2-digit", day: "2-digit",
  }).format(at);
}

function isPick(value: unknown): value is number {
  return Number.isInteger(value) && (value as number) >= 0 && (value as number) < CHOICES_PER_QUESTION;
}

export function scoreOf(questions: Question[], picks: number[]): number {
  return questions.filter((question, index) => question.answer === picks[index]).length;
}

/**
 * Everyone with the most right answers or points, in the order they played. Worked out each time rather
 * than stored, so it stays right when someone deletes their account.
 * Keep the same as TriviaGame.winners in the iOS app.
 */
export function winnersOf(playedIds: string[], scores: Record<string, number>): string[] {
  const scored = playedIds.filter((uid) => typeof scores[uid] === "number");
  const best = Math.max(...scored.map((uid) => scores[uid]));
  return scored.filter((uid) => scores[uid] === best);
}

/** Whether a game still has someone to wait for. `memberIds` leaves out deleted accounts. */
export function canSomeoneStillPlay(memberIds: string[], playerIds: string[], playedIds: string[]): boolean {
  const hasFreePlace = playerIds.length < MAX_PLAYERS;
  return memberIds.some((uid) => !playedIds.includes(uid) && (hasFreePlace || playerIds.includes(uid)));
}

/** "Logan won Trivia with 8 out of 10". An unknown name is "". */
export function resultText(winnerNames: string[], score: number): string {
  const names = winnerNames.map(memberLabel);
  const points = `${score} out of ${QUESTIONS_PER_GAME}`;
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Trivia with ${points}`
    : `${names[0]} won Trivia with ${points}`;
}

/** What app versions from before games show. */
export function cardText(starterName: string): string {
  return `${memberLabel(starterName)} started Trivia. Update Yak Yak to play.`;
}

/** The words of each kind of game. */
export const GAME_TEXTS: Record<GameKind, {name: string; card(starterName: string): string}>
  & Record<ScoredKind, {result(winnerNames: string[], score: number): string}> = {
  [GAME_KIND]: {name: GAME_NAME, card: cardText, result: resultText},
  [WORD_GUESS_KIND]: {name: WORD_GUESS_NAME, card: wordCardText, result: wordResultText},
  [GEM_BLITZ_KIND]: {name: GEM_BLITZ_NAME, card: gemCardText, result: gemResultText},
  [WORD_HUNT_KIND]: {name: WORD_HUNT_NAME, card: huntCardText, result: huntResultText},
  [LINKS_KIND]: {name: LINKS_NAME, card: linksCardText, result: linksResultText},
  [SPRINT_KIND]: {name: SPRINT_NAME, card: sprintCardText, result: sprintResultText},
  [SUDOKU_KIND]: {name: SUDOKU_NAME, card: sudokuCardText, result: sudokuResultText},
  [WORD_BOMB_KIND]: {name: WORD_BOMB_NAME, card: bombCardText},
  [QUICK_DRAW_KIND]: {name: QUICK_DRAW_NAME, card: drawCardText, result: drawResultText},
};

// ---------------------------------------------------------------
// Storage
// ---------------------------------------------------------------

export type NewGame = {chatId: string; starterUid: string; finishBy: Date} & (
  {kind: typeof GAME_KIND; level: GameLevel; questions: Question[]}
  | {kind: typeof WORD_GUESS_KIND; word: string}
  | {kind: typeof GEM_BLITZ_KIND; seed: number}
  | {kind: typeof WORD_HUNT_KIND; grid: string[]}
  | {kind: typeof LINKS_KIND; groups: LinksGroup[]; words: string[]}
  | {kind: typeof SPRINT_KIND; seed: number}
  | {kind: typeof SUDOKU_KIND} & Sudoku
  | {kind: typeof WORD_BOMB_KIND; bomb: Bomb}
  | {kind: typeof QUICK_DRAW_KIND; pack: PackId}
);

/** Like every Firestore transaction: all reads come before the first write. */
export interface GameTransaction {
  getChat(chatId: string): Promise<Data | undefined>;
  /** Those of `uids` whose account is deleted, or being deleted. */
  deletedAmong(uids: string[]): Promise<string[]>;
  /** Who `uid` has blocked. */
  getBlocked(uid: string): Promise<string[]>;
  /** The message with the game's card. */
  getCard(chatId: string, gameId: string): Promise<Data | undefined>;
  getGame(chatId: string, gameId: string): Promise<Data | undefined>;
  getResults(chatId: string, gameId: string): Promise<Data | undefined>;
  getSecrets(chatId: string, gameId: string): Promise<Data | undefined>;
  getQuestionIds(): Promise<QuestionLists>;
  getQuestions(ids: string[]): Promise<Array<Data | undefined>>;
  getHistory(chatId: string): Promise<QuestionLists>;
  /** The secret words a chat has had, oldest first, and its latest game. */
  getWordHistory(chatId: string): Promise<{words: string[]; latest?: DailyGame}>;
  /** The chat's latest game of a kind. */
  getLatest(chatId: string, kind: LatestKind): Promise<DailyGame | undefined>;
  getStartCount(uid: string): Promise<Data | undefined>;
  /** Writes the card, the chat list preview, the game, its results and its secrets (Word Bomb has neither). Returns its id. */
  createGame(game: NewGame): string;
  /** Leaves the difficulties that aren't given as they were. */
  setHistory(chatId: string, lists: Partial<QuestionLists>): void;
  setWordHistory(chatId: string, words: string[], latest: DailyGame): void;
  setLatest(chatId: string, kind: LatestKind, latest: DailyGame): void;
  setStartCount(uid: string, state: RateLimitState): void;
  /** Keeps in a game which one came of Play Again. */
  setRematch(chatId: string, gameId: string, rematchGameId: string): void;
  addPlayer(chatId: string, gameId: string, uid: string): void;
  saveAnswers(chatId: string, gameId: string, uid: string, picks: number[], score: number): void;
  saveGuesses(chatId: string, gameId: string, uid: string, guesses: string[]): void;
  /** Counts someone as having played Word Guess. */
  savePattern(chatId: string, gameId: string, uid: string, marks: string[]): void;
  /** Counts someone as having played Gem Blitz. */
  saveScore(chatId: string, gameId: string, uid: string, score: number): void;
  /** Keeps when someone's time at Word Hunt, Links, 2048 Sprint or Sudoku Mini began, in milliseconds. */
  saveStart(chatId: string, gameId: string, uid: string, startedAt: number): void;
  /** Counts someone as having played Word Hunt. */
  saveHunt(chatId: string, gameId: string, uid: string, hunt: Hunt): void;
  saveLinksGuesses(chatId: string, gameId: string, uid: string, guesses: LinksGuess[]): void;
  /** Counts someone as having played Links. */
  saveLinks(chatId: string, gameId: string, uid: string, patterns: string[], seconds: number): void;
  /** Counts someone as having played 2048 Sprint. */
  saveSprint(chatId: string, gameId: string, uid: string, sprint: Sprint): void;
  /** Counts someone as having played Sudoku Mini. */
  saveSudoku(chatId: string, gameId: string, uid: string, solve: SudokuSolve): void;
  /** Keeps how a game of Word Bomb stands. Without `finishBy` that stays as it was. */
  saveBomb(chatId: string, gameId: string, game: {bomb: Bomb; playerIds: string[]; playedIds: string[]; finishBy?: Date}): void;
  /** Ends the game, so finishDueGame doesn't find it again. */
  finishGame(chatId: string, gameId: string): void;
}

/** Document ID of a game's right answers and picks, its word and guesses, its seed, its grid and words, its groups and tries, or its Sudoku, in gameSecrets. */
export function gameSecretsId(chatId: string, gameId: string): string {
  return `${chatId}_${gameId}`;
}

export interface GameDeps {
  runTransaction<T>(fn: (tx: GameTransaction) => Promise<T>): Promise<T>;
  now(): Date;
  random(): number;
}

export interface SubmitDeps extends GameDeps {
  /** Tells people about the result. Must not throw: the answers are already saved. */
  announce(ending: GameEnding): Promise<void>;
}

/** Whether either person in a 1:1 chat blocked the other. Groups aren't affected by blocks. */
export async function isBlockedChat(tx: GameTransaction, chat: Data): Promise<boolean> {
  if (chat.isGroup === true) {
    return false;
  }
  const memberIds = memberIdsOf(chat);
  const blocked = await Promise.all(memberIds.map((uid) => tx.getBlocked(uid)));
  return blocked.some((uids) => uids.some((uid) => memberIds.includes(uid)));
}

/** The chat, and its members whose account isn't deleted. A 1:1 chat keeps deleted ones in memberIds. */
export async function openChat(tx: GameTransaction, chatId: string, uid: string): Promise<{chat: Data; activeIds: string[]}> {
  const chat = await tx.getChat(chatId);
  const memberIds = memberIdsOf(chat);
  // A missing chat and someone else's look the same, as in inviteToGroup.
  if (!chat || !memberIds.includes(uid)) {
    throw new HttpsError("permission-denied", "You are not a member of this chat.");
  }
  const deleted = await tx.deletedAmong(memberIds);
  if (deleted.includes(uid)) {
    throw new HttpsError("permission-denied", "This account was deleted.");
  }
  return {chat, activeIds: memberIds.filter((member) => !deleted.includes(member))};
}

interface OpenedGame {
  /** The game's document, and what only the server may read, as they are stored. */
  game: Data;
  secrets: Data;
  /** Who sent the card. */
  starterId: unknown;
  chat: Data;
  activeIds: string[];
  playerIds: string[];
  playedIds: string[];
  isFinished: boolean;
  content: GameContent;
}

interface TriviaContent {
  kind: typeof GAME_KIND;
  questions: Question[];
  picks: Record<string, number[]>;
  scores: Record<string, number>;
}

interface WordContent {
  kind: typeof WORD_GUESS_KIND;
  word: string;
  guesses: Record<string, string[]>;
  patterns: Record<string, string[]>;
}

interface GemContent {
  kind: typeof GEM_BLITZ_KIND;
  seed: number;
  scores: Record<string, number>;
}

interface HuntContent {
  kind: typeof WORD_HUNT_KIND;
  grid: string[];
  /** When each player's time began, in milliseconds. */
  startedAt: Record<string, number>;
  words: Record<string, string[]>;
  scores: Record<string, number>;
  bestWords: Record<string, string>;
}

interface LinksContent {
  kind: typeof LINKS_KIND;
  groups: LinksGroup[];
  /** All 16, in the order everyone gets them. */
  words: string[];
  /** When each player's time began, in milliseconds. */
  startedAt: Record<string, number>;
  guesses: Record<string, LinksGuess[]>;
  patterns: Record<string, string[]>;
  seconds: Record<string, number>;
}

interface SprintContent {
  kind: typeof SPRINT_KIND;
  seed: number;
  /** When each player's time began, in milliseconds. */
  startedAt: Record<string, number>;
  scores: Record<string, number>;
  topTiles: Record<string, number>;
}

interface SudokuContent extends Sudoku {
  kind: typeof SUDOKU_KIND;
  /** When each player's time began, in milliseconds. */
  startedAt: Record<string, number>;
  seconds: Record<string, number>;
  mistakes: Record<string, number>;
  hints: Record<string, number>;
}

/** Quick Draw keeps everything in the game's document. */
interface DrawContent {
  kind: typeof QUICK_DRAW_KIND;
}

type GameContent = DrawContent | TriviaContent | WordContent | GemContent | HuntContent | LinksContent | SprintContent
  | SudokuContent;

function contentOf(game: Data, results: Data, secrets: Data): GameContent {
  if (game.kind === QUICK_DRAW_KIND) {
    return {kind: QUICK_DRAW_KIND};
  }
  if (game.kind === GEM_BLITZ_KIND) {
    return {kind: GEM_BLITZ_KIND, seed: secrets.seed as number, scores: results.scores as Record<string, number>};
  }
  if (game.kind === WORD_HUNT_KIND) {
    return {
      kind: WORD_HUNT_KIND,
      grid: secrets.grid as string[],
      startedAt: secrets.startedAt as Record<string, number>,
      words: secrets.words as Record<string, string[]>,
      scores: results.scores as Record<string, number>,
      bestWords: results.bestWords as Record<string, string>,
    };
  }
  if (game.kind === LINKS_KIND) {
    return {
      kind: LINKS_KIND,
      groups: secrets.groups as LinksGroup[],
      words: secrets.words as string[],
      startedAt: secrets.startedAt as Record<string, number>,
      guesses: secrets.guesses as Record<string, LinksGuess[]>,
      patterns: results.patterns as Record<string, string[]>,
      seconds: results.seconds as Record<string, number>,
    };
  }
  if (game.kind === SPRINT_KIND) {
    return {
      kind: SPRINT_KIND,
      seed: secrets.seed as number,
      startedAt: secrets.startedAt as Record<string, number>,
      scores: results.scores as Record<string, number>,
      topTiles: results.topTiles as Record<string, number>,
    };
  }
  if (game.kind === SUDOKU_KIND) {
    return {
      kind: SUDOKU_KIND,
      puzzle: secrets.puzzle as string,
      solution: secrets.solution as string,
      startedAt: secrets.startedAt as Record<string, number>,
      seconds: results.seconds as Record<string, number>,
      mistakes: results.mistakes as Record<string, number>,
      hints: results.hints as Record<string, number>,
    };
  }
  return game.kind === WORD_GUESS_KIND
    ? {
      kind: WORD_GUESS_KIND,
      word: secrets.word as string,
      guesses: secrets.guesses as Record<string, string[]>,
      patterns: results.patterns as Record<string, string[]>,
    }
    : {
      kind: GAME_KIND,
      questions: secrets.questions as Question[],
      picks: secrets.picks as Record<string, number[]>,
      scores: results.scores as Record<string, number>,
    };
}

/** Everything joining and sending answers need, for a member of the chat whose card is still there. */
export async function openGame(tx: GameTransaction, chatId: string, gameId: string, uid: string): Promise<OpenedGame> {
  const {chat, activeIds} = await openChat(tx, chatId, uid);
  const [card, game, results, secrets] = await Promise.all([
    tx.getCard(chatId, gameId), tx.getGame(chatId, gameId), tx.getResults(chatId, gameId), tx.getSecrets(chatId, gameId),
  ]);
  if (card && card.deleted !== true && game?.kind === WORD_BOMB_KIND) {
    // Only wordBombPlay.ts plays it.
    throw wrongGame();
  }
  if (!card || card.deleted === true || !game || !results || !secrets) {
    throw refusal("deleted");
  }
  return {
    game,
    secrets,
    starterId: card.senderId,
    chat,
    activeIds,
    playerIds: stringList(game.playerIds),
    playedIds: stringList(game.playedIds),
    isFinished: game.status === "finished",
    content: contentOf(game, results, secrets),
  };
}

/** The result of someone who has played; undefined for anyone else. */
function resultFor(uid: string, game: OpenedGame, {questions, picks, scores}: TriviaContent): GameResult | undefined {
  return game.playedIds.includes(uid)
    ? {score: scores[uid], picks: picks[uid], questions, scores, finished: game.isFinished}
    : undefined;
}

function gemResultFor(uid: string, game: OpenedGame, {scores}: GemContent): GemResult | undefined {
  return game.playedIds.includes(uid) ? {score: scores[uid], scores, finished: game.isFinished} : undefined;
}

function huntResultFor(uid: string, game: OpenedGame, content: HuntContent): HuntResult | undefined {
  const {grid, words, scores, bestWords} = content;
  return game.playedIds.includes(uid)
    ? {score: scores[uid], words: words[uid], grid, scores, bestWords, finished: game.isFinished}
    : undefined;
}

function sprintResultFor(uid: string, game: OpenedGame, {scores, topTiles}: SprintContent): SprintResult | undefined {
  return game.playedIds.includes(uid) ? {score: scores[uid], scores, topTiles, finished: game.isFinished} : undefined;
}

function sudokuResultFor(uid: string, game: OpenedGame, content: SudokuContent): SudokuResult | undefined {
  const {puzzle, solution, seconds, mistakes, hints} = content;
  return game.playedIds.includes(uid)
    ? {puzzle, solution, seconds, mistakes, hints, finished: game.isFinished}
    : undefined;
}

/** The board of someone who is still guessing, or the result of someone who is done. */
function wordStateFor(uid: string, game: OpenedGame, {word, guesses, patterns}: WordContent): WordState {
  const board = boardOf(guesses[uid] ?? [], word);
  return game.playedIds.includes(uid)
    ? {result: {word, ...board, patterns, finished: game.isFinished}}
    : {board};
}

/** The board of someone who is still sorting, or the result of someone who is done. */
function linksStateFor(uid: string, game: OpenedGame, content: LinksContent, now: number): LinksState {
  const {groups, words, startedAt, guesses, patterns, seconds} = content;
  const board = linksBoardOf(words, groups, guesses[uid] ?? [], secondsSince(startedAt[uid], now));
  return game.playedIds.includes(uid)
    ? {result: {groups, guesses: board.guesses, patterns, seconds, finished: game.isFinished}}
    : {board};
}

/** What the winners of any kind of game are worked out from. */
type Outcome = {kind: typeof QUICK_DRAW_KIND; scores: Record<string, number>}
  | Pick<TriviaContent | GemContent | HuntContent | SprintContent, "kind" | "scores">
  | Pick<WordContent, "kind" | "patterns">
  | Pick<LinksContent, "kind" | "patterns" | "seconds">
  | Pick<SudokuContent, "kind" | "seconds">;

function outcomeOf(playedIds: string[], content: Outcome): {winners: string[]; score: number} {
  if (content.kind === LINKS_KIND) {
    const winners = linksWinnersOf(playedIds, content.patterns, content.seconds);
    return {winners, score: winners.length > 0 ? groupsFound(content.patterns[winners[0]]) : 0};
  }
  if (content.kind === SUDOKU_KIND) {
    const winners = sudokuWinnersOf(playedIds, content.seconds);
    return {winners, score: content.seconds[winners[0]]};
  }
  if (content.kind === WORD_GUESS_KIND) {
    const winners = wordWinnersOf(playedIds, content.patterns);
    return {winners, score: winners.length > 0 ? content.patterns[winners[0]].length : 0};
  }
  if (content.kind === QUICK_DRAW_KIND) {
    const winners = drawWinnersOf(playedIds, content.scores);
    return {winners, score: content.scores[winners[0]] ?? 0};
  }
  const winners = winnersOf(playedIds, content.scores);
  return {winners, score: content.scores[winners[0]]};
}

/** Undefined when nobody played. */
export function endingOf(
  chatId: string,
  gameId: string,
  chat: Data,
  playedIds: string[],
  content: Outcome,
  endedBy?: string,
): GameEnding | undefined {
  if (playedIds.length === 0) {
    return undefined;
  }
  const memberIds = memberIdsOf(chat);
  const muted = mutedUids(chat.mutedBy);
  return {
    kind: content.kind,
    chatId,
    gameId,
    title: trimmed(chat.title) ?? GAME_TEXTS[content.kind].name,
    recipients: playedIds.filter((uid) => uid !== endedBy && memberIds.includes(uid) && !muted.has(uid)),
    ...outcomeOf(playedIds, content),
  };
}

// ---------------------------------------------------------------
// Callables
// ---------------------------------------------------------------

export function parseGame(request: CallableRequestLike): {uid: string; chatId: string; gameId: string; body: Data} {
  const uid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  if (!isValidDocId(body.gameId, 128)) {
    throw new HttpsError("invalid-argument", "Missing or invalid game.");
  }
  return {uid, chatId, gameId: body.gameId, body};
}

/**
 * The game of Word Bomb a chat is playing right now, for someone who asks for a new one, or the id
 * of an older one that is still open and has to make room.
 */
async function currentBomb(
  tx: GameTransaction,
  chatId: string,
  now: number,
): Promise<{live?: StartReply; old?: string}> {
  const gameId = (await tx.getLatest(chatId, WORD_BOMB_KIND))?.gameId;
  if (gameId === undefined) {
    return {};
  }
  const [card, game] = await Promise.all([tx.getCard(chatId, gameId), tx.getGame(chatId, gameId)]);
  if (game?.status !== "open") {
    return {};
  }
  return card && card.deleted !== true && isLive(game.bomb as Bomb, now) ? {live: {gameId, already: "started"}} : {old: gameId};
}

/** The chat's game of a kind of today, for someone who asks for a new one. Undefined when they can have one. */
async function todaysGame(
  tx: GameTransaction,
  chatId: string,
  uid: string,
  name: string,
  latest: DailyGame | undefined,
  day: string,
): Promise<StartReply | undefined> {
  if (latest?.day !== day) {
    return undefined;
  }
  const {gameId} = latest;
  const [card, game] = await Promise.all([tx.getCard(chatId, gameId), tx.getGame(chatId, gameId)]);
  if (!game) {
    return undefined;
  }
  if (!card || card.deleted === true) {
    // Otherwise deleting the card would be a way to a second one. Nothing is lost if nobody tapped Play.
    if (stringList(game.playerIds).length === 0) {
      return undefined;
    }
    // Without a reason, so every app version shows this sentence.
    throw new HttpsError("failed-precondition", `Today's ${name} was deleted. Come back tomorrow for a new one.`);
  }
  const isOver = game.status === "finished" || stringList(game.playedIds).includes(uid);
  return {gameId, already: isOver ? "played" : "started"};
}

function isDailyKind(kind: unknown): kind is DailyKind {
  return kind === GEM_BLITZ_KIND || kind === WORD_HUNT_KIND || kind === LINKS_KIND || kind === SPRINT_KIND
    || kind === SUDOKU_KIND;
}

/** The chat's game of Quick Draw that is still going: two at once would split the people up. */
async function openQuickDraw(tx: GameTransaction, chatId: string): Promise<StartReply | undefined> {
  const latest = await tx.getLatest(chatId, QUICK_DRAW_KIND);
  if (!latest) {
    return undefined;
  }
  const {gameId} = latest;
  const [card, game] = await Promise.all([tx.getCard(chatId, gameId), tx.getGame(chatId, gameId)]);
  return card && card.deleted !== true && game?.status === "open" ? {gameId, already: "started"} : undefined;
}

/**
 * What Play Again in a game leads to. `gameId` is the rematch someone else started, if this person
 * can still play it. Otherwise a new one is to be kept in `from`: the last game that came of this
 * one, so everyone who taps Play Again in any of them ends up together.
 */
async function rematchOf(
  tx: GameTransaction,
  chatId: string,
  uid: string,
  kind: unknown,
  first: string,
): Promise<{from: string; gameId?: string}> {
  const read = async (gameId: string): Promise<Data | undefined> => {
    const [card, game] = await Promise.all([tx.getCard(chatId, gameId), tx.getGame(chatId, gameId)]);
    return card && card.deleted !== true ? game : undefined;
  };
  // In a live game, people are in playedIds while they still play.
  const isLiveKind = kind === WORD_BOMB_KIND || kind === QUICK_DRAW_KIND;
  const isOver = (game: Data) => game.status === "finished" || (!isLiveKind && stringList(game.playedIds).includes(uid));
  let from = first;
  let game = await read(first);
  if (!game) {
    throw refusal("deleted");
  }
  if (game.kind !== kind) {
    throw wrongGame();
  }
  if (!isOver(game)) {
    throw new HttpsError("failed-precondition", "Finish this game first.");
  }
  for (let count = 0; count < MAX_REMATCHES_READ && typeof game.rematchGameId === "string"; count += 1) {
    const gameId: string = game.rematchGameId;
    const next = await read(gameId);
    if (!next) {
      // Deleted, so a new one takes its place.
      break;
    }
    if (!isOver(next)) {
      return {from, gameId};
    }
    from = gameId;
    game = next;
  }
  return {from};
}

/** What everyone in a chat gets to play with that day. */
function newContent(kind: DailyKind, chatId: string, day: string, random: () => number) {
  switch (kind) {
  case GEM_BLITZ_KIND:
  case SPRINT_KIND:
    return {kind, seed: Math.floor(random() * SEED_LIMIT)};
  case WORD_HUNT_KIND:
    return {kind, grid: newGrid(random)};
  case SUDOKU_KIND:
    return {kind, ...newSudoku(Math.floor(random() * SEED_LIMIT))};
  case LINKS_KIND: {
    const groups = puzzleFor(chatId, day);
    return {kind, groups, words: shuffled(groups.flatMap(({words}) => words), random)};
  }
  }
}

/**
 * Starts a game and posts its card. The starter gets no place until they tap Play. A chat has one
 * game each of every kind but Trivia, Word Bomb and Quick Draw a day, the same for everyone: asking
 * again returns it. Of those two live games it has one at a time: a new Word Bomb ends the last,
 * unless that is being played, and a Quick Draw that is still going is returned.
 *
 * With `rematchOf`, the id of a game that is over for the caller, it is Play Again: everyone who
 * asks gets the same new game. A rematch isn't the chat's game of the day, and doesn't need one.
 */
export async function handleStartGame(request: CallableRequestLike, deps: GameDeps): Promise<StartReply> {
  const uid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  const {kind, level, rematchOf: earlier} = body;
  if (kind !== WORD_GUESS_KIND && kind !== WORD_BOMB_KIND && kind !== QUICK_DRAW_KIND && !isDailyKind(kind)
    && (kind !== GAME_KIND || !isLevel(level))) {
    throw new HttpsError("invalid-argument", "Choose a game to start.");
  }
  if (earlier !== undefined && (!REMATCH_KINDS.includes(kind) || !isValidDocId(earlier, 128))) {
    throw new HttpsError("invalid-argument", "This game can't be played again.");
  }
  return deps.runTransaction(async (tx) => {
    const {chat, activeIds} = await openChat(tx, chatId, uid);
    if (await isBlockedChat(tx, chat)) {
      throw refusal("unavailable");
    }
    const rematch = earlier === undefined ? undefined : await rematchOf(tx, chatId, uid, kind, earlier as string);
    if (rematch?.gameId !== undefined) {
      return {gameId: rematch.gameId};
    }
    const day = gameDay(deps.now());
    const had = kind === WORD_GUESS_KIND ? await tx.getWordHistory(chatId) : undefined;
    const latest = isDailyKind(kind) && !rematch ? await tx.getLatest(chatId, kind) : had?.latest;
    const {live, old} = kind === WORD_BOMB_KIND ? await currentBomb(tx, chatId, deps.now().getTime()) : {};
    if (live) {
      return live;
    }
    const today = kind === QUICK_DRAW_KIND
      ? await openQuickDraw(tx, chatId)
      : await todaysGame(tx, chatId, uid, GAME_TEXTS[kind].name, latest, day);
    if (today) {
      return today;
    }
    if (activeIds.length < 2) {
      throw refusal("nobodyToPlay");
    }
    const quota = applyRateLimit(await tx.getStartCount(uid), deps.now().getTime(), START_RATE_LIMIT, START_RATE_WINDOW_MS);
    if (!quota.allowed) {
      throw new HttpsError("resource-exhausted", "You've started a lot of games. Try again in an hour.");
    }
    const newGame = {chatId, starterUid: uid, finishBy: new Date(deps.now().getTime() + GAME_LENGTH_MS)};
    // Here rather than before the transaction, so only games that started count.
    const create = (game: NewGame): StartReply => {
      const gameId = tx.createGame(game);
      tx.setStartCount(uid, quota.next);
      if (rematch) {
        tx.setRematch(chatId, rematch.from, gameId);
      }
      return {gameId};
    };
    if (had) {
      // Never undefined: there are more than enough words.
      const {ids: [word], history: words} = pickQuestions([...ANSWERS], had.words, 1, deps.random)!;
      const reply = create({...newGame, kind: WORD_GUESS_KIND, word});
      tx.setWordHistory(chatId, words, {day, gameId: reply.gameId});
      return reply;
    }
    if (kind === QUICK_DRAW_KIND) {
      const reply = create({...newGame, kind, pack: DEFAULT_PACK});
      tx.setLatest(chatId, kind, {day, gameId: reply.gameId});
      return reply;
    }
    if (isDailyKind(kind)) {
      const reply = create({...newGame, ...newContent(kind, chatId, day, deps.random)});
      if (!rematch) {
        tx.setLatest(chatId, kind, {day, gameId: reply.gameId});
      }
      return reply;
    }
    if (kind === WORD_BOMB_KIND) {
      if (old !== undefined) {
        tx.finishGame(chatId, old);
      }
      const reply = create({...newGame, kind, bomb: newBomb(deps.now().getTime())});
      tx.setLatest(chatId, kind, {day, gameId: reply.gameId});
      return reply;
    }
    const [bank, history] = await Promise.all([tx.getQuestionIds(), tx.getHistory(chatId)]);
    const picked = pickForLevel(level as GameLevel, bank, history, deps.random);
    const questions = picked && (await tx.getQuestions(picked.ids)).map(parseQuestion);
    if (!picked || !questions?.every((question) => question !== undefined)) {
      throw refusal("notReady");
    }
    const reply = create({
      ...newGame,
      kind: GAME_KIND,
      level: level as GameLevel,
      questions: questions.map((question) => withShuffledChoices(question, deps.random)),
    });
    tx.setHistory(chatId, picked.history);
    return reply;
  });
}

/**
 * Takes a place and returns the questions, or the first result to someone who has played. In Word
 * Guess it returns the board so far, so a game goes on where it was left, also on another phone. In
 * Gem Blitz it returns the seed, which the whole game follows from. In Word Hunt it returns the
 * grid and how much time is left: the 90 seconds begin with the first call and don't stop, so
 * closing the app gives nobody more time to look. In Links it returns the board so far, and the
 * first call starts the time as well. In 2048 Sprint it returns the seed and how much of the 3
 * minutes is left. In Sudoku Mini it returns the puzzle and how long ago the first call was.
 */
export async function handleJoinGame(
  request: CallableRequestLike,
  deps: GameDeps,
): Promise<{questions: Array<Omit<Question, "answer">>} | {seed: number} | {grid: string[]; msLeft: number}
  | {seed: number; msLeft: number} | {puzzle: string; seconds: number} | {result: SubmitResult} | WordState | LinksState> {
  const {uid, chatId, gameId} = parseGame(request);
  return deps.runTransaction(async (tx) => {
    const game = await openGame(tx, chatId, gameId, uid);
    const {content} = game;
    if (content.kind === QUICK_DRAW_KIND) {
      throw wrongGame();
    }
    if (game.playedIds.includes(uid)) {
      switch (content.kind) {
      case WORD_GUESS_KIND:
        return wordStateFor(uid, game, content);
      case GEM_BLITZ_KIND:
        return {result: gemResultFor(uid, game, content)!};
      case WORD_HUNT_KIND:
        return {result: huntResultFor(uid, game, content)!};
      case LINKS_KIND:
        return linksStateFor(uid, game, content, deps.now().getTime());
      case SPRINT_KIND:
        return {result: sprintResultFor(uid, game, content)!};
      case SUDOKU_KIND:
        return {result: sudokuResultFor(uid, game, content)!};
      default:
        return {result: resultFor(uid, game, content)!};
      }
    }
    if (await isBlockedChat(tx, game.chat)) {
      throw refusal("unavailable");
    }
    if (game.isFinished) {
      throw refusal("ended");
    }
    if (!game.playerIds.includes(uid)) {
      if (game.playerIds.length >= MAX_PLAYERS) {
        throw refusal("full");
      }
      tx.addPlayer(chatId, gameId, uid);
    }
    switch (content.kind) {
    case WORD_GUESS_KIND:
      return wordStateFor(uid, game, content);
    case GEM_BLITZ_KIND:
      return {seed: content.seed};
    case WORD_HUNT_KIND: {
      const now = deps.now().getTime();
      const startedAt = content.startedAt[uid];
      if (startedAt === undefined) {
        tx.saveStart(chatId, gameId, uid, now);
      }
      return {grid: content.grid, msLeft: huntMsLeft(startedAt ?? now, now)};
    }
    case LINKS_KIND: {
      const now = deps.now().getTime();
      if (content.startedAt[uid] === undefined) {
        tx.saveStart(chatId, gameId, uid, now);
      }
      return linksStateFor(uid, game, content, now);
    }
    case SPRINT_KIND: {
      const now = deps.now().getTime();
      const startedAt = content.startedAt[uid];
      if (startedAt === undefined) {
        tx.saveStart(chatId, gameId, uid, now);
      }
      return {seed: content.seed, msLeft: sprintMsLeft(startedAt ?? now, now)};
    }
    case SUDOKU_KIND: {
      const now = deps.now().getTime();
      const startedAt = content.startedAt[uid];
      if (startedAt === undefined) {
        tx.saveStart(chatId, gameId, uid, now);
      }
      return {puzzle: content.puzzle, seconds: secondsSince(startedAt, now)};
    }
    default:
      return {questions: content.questions.map(({text, choices}) => ({text, choices}))};
    }
  });
}

/** Sending answers or a guess needs a place in a game that is still going. */
async function requireTurn(tx: GameTransaction, game: OpenedGame, uid: string): Promise<void> {
  if (await isBlockedChat(tx, game.chat)) {
    throw refusal("unavailable");
  }
  if (game.isFinished) {
    throw refusal("ended");
  }
  if (!game.playerIds.includes(uid)) {
    throw refusal("notJoined");
  }
}

export function wrongGame(): HttpsError {
  return new HttpsError("invalid-argument", "That's not how this game is played.");
}

function parseAnswers(value: unknown): number[] {
  if (!Array.isArray(value) || value.length !== QUESTIONS_PER_GAME || !value.every(isPick)) {
    throw new HttpsError("invalid-argument", "Answer every question first.");
  }
  return value;
}

/** Plays the moves again. What the app says the score is doesn't count. */
function parseGemScore(seed: number, moves: unknown): number {
  const score = gemScoreOf(seed, moves);
  if (score === undefined) {
    throw new HttpsError("invalid-argument", "These moves don't fit this game.");
  }
  return score;
}

/** Looks the words up again. What the app says the score is doesn't count. */
function parseHunt(grid: string[], words: unknown): Hunt {
  const hunt = huntOf(grid, words);
  if (!hunt) {
    throw new HttpsError("invalid-argument", "These words don't fit this game.");
  }
  return hunt;
}

async function submitHunt(
  tx: GameTransaction,
  game: OpenedGame,
  content: HuntContent,
  {uid, chatId, gameId, body}: ReturnType<typeof parseGame>,
): Promise<{result: HuntResult; ending?: GameEnding}> {
  const earlier = huntResultFor(uid, game, content);
  if (earlier) {
    return {result: earlier};
  }
  await requireTurn(tx, game, uid);
  const hunt = parseHunt(content.grid, body.words);
  const {words, score, bestWord} = hunt;
  const playedIds = [...game.playedIds, uid];
  const scores = {...content.scores, [uid]: score};
  const bestWords = bestWord ? {...content.bestWords, [uid]: bestWord} : content.bestWords;
  const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
  tx.saveHunt(chatId, gameId, uid, hunt);
  if (finished) {
    tx.finishGame(chatId, gameId);
  }
  return {
    result: {score, words, grid: content.grid, scores, bestWords, finished},
    ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, {kind: WORD_HUNT_KIND, scores}, uid) : undefined,
  };
}

async function submitSprint(
  tx: GameTransaction,
  game: OpenedGame,
  content: SprintContent,
  {uid, chatId, gameId, body}: ReturnType<typeof parseGame>,
): Promise<{result: SprintResult; ending?: GameEnding}> {
  const earlier = sprintResultFor(uid, game, content);
  if (earlier) {
    return {result: earlier};
  }
  await requireTurn(tx, game, uid);
  // Plays the moves again. What the app says the score is doesn't count.
  const sprint = sprintOf(content.seed, body.moves);
  if (!sprint) {
    throw new HttpsError("invalid-argument", "These moves don't fit this game.");
  }
  const {score, topTile} = sprint;
  const playedIds = [...game.playedIds, uid];
  const scores = {...content.scores, [uid]: score};
  const topTiles = {...content.topTiles, [uid]: topTile};
  const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
  tx.saveSprint(chatId, gameId, uid, sprint);
  if (finished) {
    tx.finishGame(chatId, gameId);
  }
  return {
    result: {score, scores, topTiles, finished},
    ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, {kind: SPRINT_KIND, scores}, uid) : undefined,
  };
}

async function submitSudoku(
  tx: GameTransaction,
  game: OpenedGame,
  content: SudokuContent,
  {uid, chatId, gameId, body}: ReturnType<typeof parseGame>,
  now: number,
): Promise<{result: SudokuResult; ending?: GameEnding}> {
  const earlier = sudokuResultFor(uid, game, content);
  if (earlier) {
    return {result: earlier};
  }
  await requireTurn(tx, game, uid);
  const solve = sudokuSolveOf(content, body, secondsSince(content.startedAt[uid], now));
  if (!solve) {
    throw new HttpsError("invalid-argument", "This board isn't the solution.");
  }
  const {puzzle, solution} = content;
  const playedIds = [...game.playedIds, uid];
  const seconds = {...content.seconds, [uid]: solve.seconds};
  const mistakes = {...content.mistakes, [uid]: solve.mistakes};
  const hints = {...content.hints, [uid]: solve.hints};
  const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
  tx.saveSudoku(chatId, gameId, uid, solve);
  if (finished) {
    tx.finishGame(chatId, gameId);
  }
  return {
    result: {puzzle, solution, seconds, mistakes, hints, finished},
    ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, {kind: SUDOKU_KIND, seconds}, uid) : undefined,
  };
}

/**
 * Counts someone's answers, moves, words or board once, and ends the game when there is nobody left to
 * wait for. The words of Word Hunt and the moves of 2048 Sprint may come after the time is up:
 * the app stops taking new ones by itself, and without a connection it can only send them later.
 * The time for Sudoku Mini runs until the full board gets here.
 */
export async function handleSubmitGame(
  request: CallableRequestLike,
  deps: SubmitDeps,
): Promise<{result: SubmitResult}> {
  const {uid, chatId, gameId, body} = parseGame(request);
  const {result, ending} = await deps.runTransaction<{result: SubmitResult; ending?: GameEnding}>(async (tx) => {
    const game = await openGame(tx, chatId, gameId, uid);
    const {content} = game;
    if (content.kind === WORD_GUESS_KIND || content.kind === LINKS_KIND || content.kind === QUICK_DRAW_KIND) {
      throw wrongGame();
    }
    if (content.kind === WORD_HUNT_KIND) {
      return submitHunt(tx, game, content, {uid, chatId, gameId, body});
    }
    if (content.kind === SPRINT_KIND) {
      return submitSprint(tx, game, content, {uid, chatId, gameId, body});
    }
    if (content.kind === SUDOKU_KIND) {
      return submitSudoku(tx, game, content, {uid, chatId, gameId, body}, deps.now().getTime());
    }
    const earlier = content.kind === GEM_BLITZ_KIND ? gemResultFor(uid, game, content) : resultFor(uid, game, content);
    if (earlier) {
      // Also when these answers ended the game and the first reply was lost.
      return {result: earlier};
    }
    await requireTurn(tx, game, uid);
    if (content.kind === GEM_BLITZ_KIND) {
      const score = parseGemScore(content.seed, body.moves);
      const playedIds = [...game.playedIds, uid];
      const scores = {...content.scores, [uid]: score};
      const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
      tx.saveScore(chatId, gameId, uid, score);
      if (finished) {
        tx.finishGame(chatId, gameId);
      }
      return {
        result: {score, scores, finished},
        ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, {kind: GEM_BLITZ_KIND, scores}, uid) : undefined,
      };
    }
    const picks = parseAnswers(body.answers);
    const score = scoreOf(content.questions, picks);
    const playedIds = [...game.playedIds, uid];
    const scores = {...content.scores, [uid]: score};
    const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
    tx.saveAnswers(chatId, gameId, uid, picks, score);
    if (finished) {
      tx.finishGame(chatId, gameId);
    }
    return {
      result: {score, picks, questions: content.questions, scores, finished},
      ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, {kind: GAME_KIND, scores}, uid) : undefined,
    };
  });
  // Only the call that ended the game gets here with an ending, so it is announced once.
  if (ending) {
    await deps.announce(ending);
  }
  return {result};
}

function parseGuess(body: Data): {guess: string; turn: number} {
  const {guess, turn} = body;
  if (!isGuess(guess) || !Number.isInteger(turn) || (turn as number) < 0) {
    throw new HttpsError("invalid-argument", "Enter a word with five letters.");
  }
  return {guess, turn: turn as number};
}

/**
 * Judges one guess at the word and keeps it. The last guess someone has also ends the game when
 * there is nobody left to wait for.
 *
 * `turn` is how many guesses the app knew of. When that isn't how many there are, this one was
 * sent twice or another phone was faster: then nothing is counted, and the reply says how the
 * game stands.
 */
export async function handleGuessWord(request: CallableRequestLike, deps: SubmitDeps): Promise<WordState> {
  const {uid, chatId, gameId, body} = parseGame(request);
  const {guess, turn} = parseGuess(body);
  const {state, ending} = await deps.runTransaction<{state: WordState; ending?: GameEnding}>(async (tx) => {
    const game = await openGame(tx, chatId, gameId, uid);
    const {content} = game;
    if (content.kind !== WORD_GUESS_KIND) {
      throw wrongGame();
    }
    if (game.playedIds.includes(uid)) {
      return {state: wordStateFor(uid, game, content)};
    }
    await requireTurn(tx, game, uid);
    const earlier = content.guesses[uid] ?? [];
    if (turn !== earlier.length) {
      return {state: wordStateFor(uid, game, content)};
    }
    if (!isWord(guess)) {
      throw refusal("notAWord");
    }
    const guesses = [...earlier, guess];
    const board = boardOf(guesses, content.word);
    tx.saveGuesses(chatId, gameId, uid, guesses);
    if (!isDone(board.marks)) {
      return {state: {board}};
    }
    const playedIds = [...game.playedIds, uid];
    const patterns = {...content.patterns, [uid]: board.marks};
    const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
    tx.savePattern(chatId, gameId, uid, board.marks);
    if (finished) {
      tx.finishGame(chatId, gameId);
    }
    return {
      state: {result: {word: content.word, ...board, patterns, finished}},
      ending: finished
        ? endingOf(chatId, gameId, game.chat, playedIds, {kind: WORD_GUESS_KIND, patterns}, uid)
        : undefined,
    };
  });
  // As in handleSubmitGame, only the call that ended the game has an ending.
  if (ending) {
    await deps.announce(ending);
  }
  return state;
}

/**
 * Judges one try at a group of Links and keeps it. The last one someone has also ends the game
 * when there is nobody left to wait for. `turn` is as in handleGuessWord. The same four words
 * again aren't counted either.
 */
export async function handleGuessLinks(request: CallableRequestLike, deps: SubmitDeps): Promise<LinksState> {
  const {uid, chatId, gameId, body} = parseGame(request);
  const {words: sent, turn} = body;
  const {state, ending} = await deps.runTransaction<{state: LinksState; ending?: GameEnding}>(async (tx) => {
    const game = await openGame(tx, chatId, gameId, uid);
    const {content} = game;
    if (content.kind !== LINKS_KIND) {
      throw wrongGame();
    }
    const now = deps.now().getTime();
    const current = linksStateFor(uid, game, content, now);
    if ("result" in current) {
      return {state: current};
    }
    await requireTurn(tx, game, uid);
    const earlier = content.guesses[uid] ?? [];
    if (turn !== earlier.length) {
      return {state: current};
    }
    if (!isLinksGuess(sent, current.board)) {
      throw new HttpsError("invalid-argument", "Choose four words first.");
    }
    if (wasGuessed(sent, earlier)) {
      return {state: current};
    }
    const guesses = [...earlier, {words: sent}];
    const {groups} = content;
    const seconds = secondsSince(content.startedAt[uid], now);
    const board = linksBoardOf(content.words, groups, guesses, seconds);
    const own = patternsOf(guesses, groups);
    tx.saveLinksGuesses(chatId, gameId, uid, guesses);
    if (!isLinksDone(own)) {
      return {state: {board}};
    }
    const playedIds = [...game.playedIds, uid];
    const outcome = {
      kind: LINKS_KIND as typeof LINKS_KIND,
      patterns: {...content.patterns, [uid]: own},
      seconds: {...content.seconds, [uid]: seconds},
    };
    const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
    tx.saveLinks(chatId, gameId, uid, own, seconds);
    if (finished) {
      tx.finishGame(chatId, gameId);
    }
    return {
      state: {result: {groups, guesses: board.guesses, patterns: outcome.patterns, seconds: outcome.seconds, finished}},
      ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, outcome, uid) : undefined,
    };
  });
  // As in handleSubmitGame, only the call that ended the game has an ending.
  if (ending) {
    await deps.announce(ending);
  }
  return state;
}

/** What a stored game and its results say about who won. */
function storedOutcome(kind: unknown, results: Data | undefined): Outcome {
  const patterns = (results?.patterns ?? {}) as Record<string, string[]>;
  if (kind === WORD_GUESS_KIND) {
    return {kind, patterns};
  }
  if (kind === LINKS_KIND) {
    return {kind, patterns, seconds: (results?.seconds ?? {}) as Record<string, number>};
  }
  if (kind === SUDOKU_KIND) {
    return {kind, seconds: (results?.seconds ?? {}) as Record<string, number>};
  }
  return {
    kind: kind === GEM_BLITZ_KIND || kind === WORD_HUNT_KIND || kind === SPRINT_KIND || kind === QUICK_DRAW_KIND
      ? kind : GAME_KIND,
    scores: (results?.scores ?? {}) as Record<string, number>,
  };
}

/**
 * Ends a game whose time is up. Returns who to tell; undefined when there is nobody, or when
 * the game had already ended.
 */
export function finishDueGame(chatId: string, gameId: string, deps: GameDeps): Promise<GameEnding | undefined> {
  return deps.runTransaction(async (tx) => {
    const [chat, card, game, results] = await Promise.all([
      tx.getChat(chatId), tx.getCard(chatId, gameId), tx.getGame(chatId, gameId), tx.getResults(chatId, gameId),
    ]);
    const finishBy = game?.finishBy as {toMillis(): number} | undefined;
    if (!game || game.status !== "open" || !finishBy || finishBy.toMillis() > deps.now().getTime()) {
      return undefined;
    }
    const isQuiet = !chat || !card || card.deleted === true || await isBlockedChat(tx, chat);
    tx.finishGame(chatId, gameId);
    return isQuiet || game.kind === WORD_BOMB_KIND
      ? undefined
      : endingOf(chatId, gameId, chat, stringList(game.playedIds), storedOutcome(game.kind, results));
  });
}
