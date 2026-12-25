/**
 * Pure logic for games in a chat. Trivia is the only one: everyone in the chat can answer the
 * same 10 questions, each in their own time within a day. The app can't write any of it, so
 * nobody can see an answer before playing or change a score. Firestore access is injected, as
 * in groupInvites.ts; index.ts wires it to the Admin SDK.
 *
 * What each document holds, and who can read it, is in firestore.rules. The requests, replies
 * and refusals the app relies on are in firebase/tests/gameContract.json, which tests both sides.
 */
import {HttpsError} from "firebase-functions/https";
import {MAX_GROUP_MEMBERS, memberIdsOf, parseChatId, trimmed} from "./groupInvites";
import {
  applyRateLimit,
  isValidDocId,
  requestObject,
  requireAuthUid,
  type CallableRequestLike,
  type RateLimitState,
} from "./members";
import {mutedUids, stringList} from "./push";
import {memberLabel} from "./systemMessages";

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
export const START_RATE_LIMIT = 10;
export const START_RATE_WINDOW_MS = 60 * 60 * 1000;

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

/** Who to tell that a game ended, and what the message is worked out from. */
export interface GameEnding {
  chatId: string;
  gameId: string;
  title: string;
  recipients: string[];
  winners: string[];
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
} as const;

export type RefusalReason = keyof typeof REFUSALS;

function refusal(reason: RefusalReason): HttpsError {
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

function isPick(value: unknown): value is number {
  return Number.isInteger(value) && (value as number) >= 0 && (value as number) < CHOICES_PER_QUESTION;
}

export function scoreOf(questions: Question[], picks: number[]): number {
  return questions.filter((question, index) => question.answer === picks[index]).length;
}

/**
 * Everyone with the most right answers, in the order they played. Worked out each time rather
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

// ---------------------------------------------------------------
// Storage
// ---------------------------------------------------------------

export interface NewGame {
  chatId: string;
  level: GameLevel;
  starterUid: string;
  questions: Question[];
  finishBy: Date;
}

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
  getStartCount(uid: string): Promise<Data | undefined>;
  /** Writes the card, the chat list preview, the game, its results and its secrets. Returns its id. */
  createGame(game: NewGame): string;
  /** Leaves the difficulties that aren't given as they were. */
  setHistory(chatId: string, lists: Partial<QuestionLists>): void;
  setStartCount(uid: string, state: RateLimitState): void;
  addPlayer(chatId: string, gameId: string, uid: string): void;
  saveAnswers(chatId: string, gameId: string, uid: string, picks: number[], score: number): void;
  /** Ends the game, so finishDueGame doesn't find it again. */
  finishGame(chatId: string, gameId: string): void;
}

/** Document ID of a game's right answers and picks, in gameSecrets. */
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
async function isBlockedChat(tx: GameTransaction, chat: Data): Promise<boolean> {
  if (chat.isGroup === true) {
    return false;
  }
  const memberIds = memberIdsOf(chat);
  const blocked = await Promise.all(memberIds.map((uid) => tx.getBlocked(uid)));
  return blocked.some((uids) => uids.some((uid) => memberIds.includes(uid)));
}

/** The chat, and its members whose account isn't deleted. A 1:1 chat keeps deleted ones in memberIds. */
async function openChat(tx: GameTransaction, chatId: string, uid: string): Promise<{chat: Data; activeIds: string[]}> {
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
  chat: Data;
  activeIds: string[];
  playerIds: string[];
  playedIds: string[];
  questions: Question[];
  picks: Record<string, number[]>;
  scores: Record<string, number>;
  isFinished: boolean;
}

/** Everything joining and sending answers need, for a member of the chat whose card is still there. */
async function openGame(tx: GameTransaction, chatId: string, gameId: string, uid: string): Promise<OpenedGame> {
  const {chat, activeIds} = await openChat(tx, chatId, uid);
  const [card, game, results, secrets] = await Promise.all([
    tx.getCard(chatId, gameId), tx.getGame(chatId, gameId), tx.getResults(chatId, gameId), tx.getSecrets(chatId, gameId),
  ]);
  if (!card || card.deleted === true || !game || !results || !secrets) {
    throw refusal("deleted");
  }
  return {
    chat,
    activeIds,
    playerIds: stringList(game.playerIds),
    playedIds: stringList(game.playedIds),
    questions: secrets.questions as Question[],
    picks: secrets.picks as Record<string, number[]>,
    scores: results.scores as Record<string, number>,
    isFinished: game.status === "finished",
  };
}

/** The result of someone who has played; undefined for anyone else. */
function resultFor(uid: string, game: OpenedGame): GameResult | undefined {
  return game.playedIds.includes(uid)
    ? {
      score: game.scores[uid],
      picks: game.picks[uid],
      questions: game.questions,
      scores: game.scores,
      finished: game.isFinished,
    }
    : undefined;
}

/** Undefined when nobody played. */
function endingOf(
  chatId: string,
  gameId: string,
  chat: Data,
  playedIds: string[],
  scores: Record<string, number>,
  endedBy?: string,
): GameEnding | undefined {
  const winners = winnersOf(playedIds, scores);
  if (winners.length === 0) {
    return undefined;
  }
  const memberIds = memberIdsOf(chat);
  const muted = mutedUids(chat.mutedBy);
  return {
    chatId,
    gameId,
    title: trimmed(chat.title) ?? GAME_NAME,
    recipients: playedIds.filter((uid) => uid !== endedBy && memberIds.includes(uid) && !muted.has(uid)),
    winners,
    score: scores[winners[0]],
  };
}

// ---------------------------------------------------------------
// Callables
// ---------------------------------------------------------------

function parseGame(request: CallableRequestLike): {uid: string; chatId: string; gameId: string; body: Data} {
  const uid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  if (!isValidDocId(body.gameId, 128)) {
    throw new HttpsError("invalid-argument", "Missing or invalid game.");
  }
  return {uid, chatId, gameId: body.gameId, body};
}

/** Starts a game and posts its card. The starter gets no place until they tap Play. */
export async function handleStartGame(request: CallableRequestLike, deps: GameDeps): Promise<{gameId: string}> {
  const uid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  const {kind, level} = body;
  if (kind !== GAME_KIND || !isLevel(level)) {
    throw new HttpsError("invalid-argument", "Choose a game to start.");
  }
  return deps.runTransaction(async (tx) => {
    const {chat, activeIds} = await openChat(tx, chatId, uid);
    if (await isBlockedChat(tx, chat)) {
      throw refusal("unavailable");
    }
    if (activeIds.length < 2) {
      throw refusal("nobodyToPlay");
    }
    const [count, bank, history] = await Promise.all([
      tx.getStartCount(uid), tx.getQuestionIds(), tx.getHistory(chatId),
    ]);
    const quota = applyRateLimit(count, deps.now().getTime(), START_RATE_LIMIT, START_RATE_WINDOW_MS);
    if (!quota.allowed) {
      throw new HttpsError("resource-exhausted", "You've started a lot of games. Try again in an hour.");
    }
    const picked = pickForLevel(level, bank, history, deps.random);
    const questions = picked && (await tx.getQuestions(picked.ids)).map(parseQuestion);
    if (!picked || !questions?.every((question) => question !== undefined)) {
      throw refusal("notReady");
    }
    const gameId = tx.createGame({
      chatId,
      level,
      starterUid: uid,
      questions: questions.map((question) => withShuffledChoices(question, deps.random)),
      finishBy: new Date(deps.now().getTime() + GAME_LENGTH_MS),
    });
    tx.setHistory(chatId, picked.history);
    // Here rather than before the transaction, so only games that started count.
    tx.setStartCount(uid, quota.next);
    return {gameId};
  });
}

/** Takes a place and returns the questions, or the first result to someone who has played. */
export async function handleJoinGame(
  request: CallableRequestLike,
  deps: GameDeps,
): Promise<{questions: Array<Omit<Question, "answer">>} | {result: GameResult}> {
  const {uid, chatId, gameId} = parseGame(request);
  return deps.runTransaction(async (tx) => {
    const game = await openGame(tx, chatId, gameId, uid);
    const result = resultFor(uid, game);
    if (result) {
      return {result};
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
    return {questions: game.questions.map(({text, choices}) => ({text, choices}))};
  });
}

function parseAnswers(value: unknown): number[] {
  if (!Array.isArray(value) || value.length !== QUESTIONS_PER_GAME || !value.every(isPick)) {
    throw new HttpsError("invalid-argument", "Answer every question first.");
  }
  return value;
}

/** Counts someone's answers once, and ends the game when there is nobody left to wait for. */
export async function handleSubmitGame(
  request: CallableRequestLike,
  deps: SubmitDeps,
): Promise<{result: GameResult}> {
  const {uid, chatId, gameId, body} = parseGame(request);
  const {result, ending} = await deps.runTransaction(async (tx) => {
    const game = await openGame(tx, chatId, gameId, uid);
    const earlier = resultFor(uid, game);
    if (earlier) {
      // Also when these answers ended the game and the first reply was lost.
      return {result: earlier, ending: undefined};
    }
    if (await isBlockedChat(tx, game.chat)) {
      throw refusal("unavailable");
    }
    if (game.isFinished) {
      throw refusal("ended");
    }
    if (!game.playerIds.includes(uid)) {
      throw refusal("notJoined");
    }
    const picks = parseAnswers(body.answers);
    const score = scoreOf(game.questions, picks);
    const playedIds = [...game.playedIds, uid];
    const scores = {...game.scores, [uid]: score};
    const finished = !canSomeoneStillPlay(game.activeIds, game.playerIds, playedIds);
    tx.saveAnswers(chatId, gameId, uid, picks, score);
    if (finished) {
      tx.finishGame(chatId, gameId);
    }
    return {
      result: {score, picks, questions: game.questions, scores, finished},
      ending: finished ? endingOf(chatId, gameId, game.chat, playedIds, scores, uid) : undefined,
    };
  });
  // Only the call that ended the game gets here with an ending, so it is announced once.
  if (ending) {
    await deps.announce(ending);
  }
  return {result};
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
    return isQuiet
      ? undefined
      : endingOf(chatId, gameId, chat, stringList(game.playedIds), (results?.scores ?? {}) as Record<string, number>);
  });
}
