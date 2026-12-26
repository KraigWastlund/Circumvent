/**
 * Playing Quick Draw. One callable, playQuickDraw, does everything, so its server is still warm when
 * the next guess comes:
 *
 * - "join": takes a place, says someone is watching, and gives the drawer their word. Apps call it
 *   when the game opens or comes back, and when their player's turn to draw begins.
 * - "guess": judges one guess. The first right one ends the round.
 * - "next": goes on when the time of a round or its reveal is up. Anyone may ask, also several at once.
 *
 * Everyone follows `live` in the game's document, and the strokes, which the drawer's app writes
 * itself. See firestore.rules for both, and quickDraw.ts for the rules of the game.
 */
import {HttpsError} from "firebase-functions/https";
import {
  endingOf,
  isBlockedChat,
  MAX_PLAYERS,
  openGame,
  parseGame,
  pickQuestions,
  refusal,
  type GameEnding,
  type GameTransaction,
} from "./games";
import type {CallableRequestLike} from "./members";
import {
  IDLE_MS,
  isRightGuess,
  LATE_GUESS_MS,
  MAX_GUESS_LENGTH,
  newRound,
  nextDrawer,
  paused,
  QUICK_DRAW_KIND,
  revealed,
  WATCHING_MS,
  type DrawSecrets,
  type LiveState,
} from "./quickDraw";
import {wordsOf} from "./quickDrawWords";

type Data = Record<string, unknown>;

/** A change of round. What isn't given stays. */
export interface DrawChange {
  live: LiveState;
  finishBy?: Date;
  /** Everyone who was there for a round, in the order they came. */
  playedIds?: string[];
  secrets?: DrawSecrets;
}

export interface QuickDrawTransaction extends GameTransaction {
  /** When each person's app last said they are watching, in milliseconds. */
  getWatching(chatId: string, gameId: string): Promise<Record<string, number>>;
  /** The words a chat has had, oldest first. */
  getDrawnWords(chatId: string): Promise<string[]>;
  setDrawnWords(chatId: string, words: string[]): void;
  setWatching(chatId: string, gameId: string, uid: string): void;
  /** Also keeps the scores and the number of rounds in the results. */
  saveDraw(chatId: string, gameId: string, change: DrawChange): void;
  /** A wrong guess, for everyone to see. */
  addDrawGuess(chatId: string, gameId: string, guess: {round: number; uid: string; text: string}): void;
}

export interface QuickDrawDeps {
  runTransaction<T>(fn: (tx: QuickDrawTransaction) => Promise<T>): Promise<T>;
  now(): Date;
  random(): number;
  /** Must not throw, like the next one: the round is already saved. */
  announce(ending: GameEnding): Promise<void>;
  /** Deletes strokes, guesses and drafts of the rounds before this one; without one, everything but the results. */
  cleanUp(chatId: string, gameId: string, beforeRound?: number): Promise<void>;
}

export interface QuickDrawReply {
  /** The server's clock in milliseconds, which every `endsAt` goes by. */
  now: number;
  /** Which round the word is for, or the guess was judged in. */
  round: number;
  /** Only for the drawer, while they draw. */
  word?: string;
  /** Only for a guess that was judged. */
  correct?: boolean;
}

/** `live` as it is stored, with a time of Firestore's own. */
export function liveOf(stored: unknown): LiveState {
  const {endsAt, ...live} = stored as Omit<LiveState, "endsAt"> & {endsAt?: {toMillis(): number}};
  return endsAt ? {...live, endsAt: endsAt.toMillis()} : live;
}

type Opened = Awaited<ReturnType<typeof openGame>>;

interface Table {
  tx: QuickDrawTransaction;
  chatId: string;
  gameId: string;
  uid: string;
  opened: Opened;
  playerIds: string[];
  live: LiveState;
  secrets: DrawSecrets;
  pack: unknown;
  /** Players who are in the game right now, the caller too. */
  watching: string[];
  now: number;
}

interface Outcome {
  live: LiveState;
  word?: string;
  ending?: GameEnding;
  isFinished?: boolean;
}

/** Reads everything first. The caller counts as watching. */
async function sitDown(
  tx: QuickDrawTransaction,
  {uid, chatId, gameId}: {uid: string; chatId: string; gameId: string},
  now: number,
): Promise<Table> {
  const [opened, seen] = await Promise.all([openGame(tx, chatId, gameId, uid), tx.getWatching(chatId, gameId)]);
  const {game, secrets, activeIds} = opened;
  if (game.kind !== QUICK_DRAW_KIND) {
    throw new HttpsError("invalid-argument", "That's not how this game is played.");
  }
  const playerIds = opened.playerIds.includes(uid) ? opened.playerIds : [...opened.playerIds, uid];
  return {
    tx, chatId, gameId, uid, opened, playerIds, now,
    live: liveOf(game.live),
    secrets: {word: secrets.word as string | undefined, drewIn: (secrets.drewIn ?? {}) as Record<string, number>},
    pack: secrets.pack,
    watching: playerIds.filter((id) => activeIds.includes(id) && (id === uid || (seen[id] ?? 0) > now - WATCHING_MS)),
  };
}

/** Goes on with the game if it is time to. Everything else has been read by now, except the words. */
async function goOn(table: Table, random: () => number): Promise<Outcome> {
  const {tx, chatId, gameId, uid, opened, playerIds, live, secrets, watching, now} = table;
  if (live.phase !== "waiting" && (live.endsAt ?? 0) > now) {
    return {live, word: secrets.word};
  }
  if (live.phase === "drawing") {
    const next = revealed(live, secrets.word ?? "", now);
    write(table, {live: next});
    return {live: next};
  }
  if (live.phase === "reveal" && live.round >= live.rounds) {
    const next = paused(live);
    tx.saveDraw(chatId, gameId, {live: next});
    tx.finishGame(chatId, gameId);
    const ending = endingOf(chatId, gameId, opened.chat, opened.playedIds, {kind: QUICK_DRAW_KIND, scores: live.scores}, uid);
    return {
      live: next,
      isFinished: true,
      // The others who are watching see it on their screen.
      ending: ending && {...ending, recipients: ending.recipients.filter((id) => !watching.includes(id))},
    };
  }
  if (watching.length < 2) {
    if (live.phase === "waiting") {
      return {live};
    }
    const next = paused(live);
    write(table, {live: next});
    return {live: next};
  }
  // Never undefined: a pack is never empty.
  const {ids: [word], history} = pickQuestions(wordsOf(table.pack), await tx.getDrawnWords(chatId), 1, random)!;
  const drawerId = nextDrawer(playerIds, watching, secrets.drewIn);
  const next = newRound(live, drawerId, word, playerIds.length, now);
  tx.setDrawnWords(chatId, history);
  write(table, {
    live: next,
    finishBy: new Date(now + IDLE_MS),
    playedIds: [...opened.playedIds, ...watching.filter((id) => !opened.playedIds.includes(id))],
    secrets: {word, drewIn: {...secrets.drewIn, [drawerId]: next.round}},
  });
  return {live: next, word};
}

function write({tx, chatId, gameId}: Table, change: DrawChange): void {
  tx.saveDraw(chatId, gameId, change);
}

function parseTurn(body: Data): {guess: string; round: number} {
  const {guess, round} = body;
  const text = typeof guess === "string" ? guess.trim().replace(/\s+/g, " ") : "";
  if (text === "" || text.length > MAX_GUESS_LENGTH || !Number.isInteger(round)) {
    throw new HttpsError("invalid-argument", "Enter a guess first.");
  }
  return {guess: text, round: round as number};
}

export async function handlePlayQuickDraw(request: CallableRequestLike, deps: QuickDrawDeps): Promise<QuickDrawReply> {
  const {uid, chatId, gameId, body} = parseGame(request);
  const {action} = body;
  if (action !== "join" && action !== "guess" && action !== "next") {
    throw new HttpsError("invalid-argument", "That's not how this game is played.");
  }
  const turn = action === "guess" ? parseTurn(body) : undefined;
  const {before, outcome, reply} = await deps.runTransaction(async (tx) => {
    const now = deps.now().getTime();
    const table = await sitDown(tx, {uid, chatId, gameId}, now);
    const {opened, live, secrets} = table;
    if (await isBlockedChat(tx, opened.chat)) {
      throw refusal("unavailable");
    }
    if (opened.isFinished) {
      throw refusal("ended");
    }
    const isPlayer = opened.playerIds.includes(uid);
    if (turn) {
      if (!isPlayer) {
        throw refusal("notJoined");
      }
      if (live.phase !== "drawing" || live.round !== turn.round || now > (live.endsAt ?? 0) + LATE_GUESS_MS) {
        // Someone else was faster, or the time is up. The app sees which by itself.
        return {before: live, outcome: {live}, reply: {now, round: live.round}};
      }
      if (live.drawerId === uid) {
        throw new HttpsError("invalid-argument", "It's your turn to draw.");
      }
      const correct = isRightGuess(turn.guess, secrets.word ?? "");
      if (!correct) {
        tx.addDrawGuess(chatId, gameId, {round: live.round, uid, text: turn.guess});
        return {before: live, outcome: {live}, reply: {now, round: live.round, correct}};
      }
      const next = revealed(live, secrets.word ?? "", now, uid);
      // Also someone who came after the round began.
      const playedIds = opened.playedIds.includes(uid) ? opened.playedIds : [...opened.playedIds, uid];
      tx.saveDraw(chatId, gameId, {live: next, playedIds});
      return {before: live, outcome: {live: next}, reply: {now, round: live.round, correct}};
    }
    if (!isPlayer) {
      if (action === "next") {
        throw refusal("notJoined");
      }
      if (opened.playerIds.length >= MAX_PLAYERS) {
        throw refusal("full");
      }
    }
    const result = await goOn(table, deps.random);
    if (!isPlayer) {
      tx.addPlayer(chatId, gameId, uid);
    }
    if (action === "join") {
      tx.setWatching(chatId, gameId, uid);
    }
    const isDrawing = result.live.phase === "drawing" && result.live.drawerId === uid;
    return {
      before: live,
      outcome: result,
      reply: {now, round: result.live.round, ...(isDrawing && result.word ? {word: result.word} : {})},
    };
  });
  const {live, isFinished, ending} = outcome as Outcome;
  if (isFinished) {
    await deps.cleanUp(chatId, gameId);
  } else if (live.round > before.round && live.round > 1) {
    await deps.cleanUp(chatId, gameId, live.round);
  }
  if (ending) {
    await deps.announce(ending);
  }
  return reply;
}
