/** What the apps ask for while they show a game of Word Bomb (see wordBomb.ts). games.ts starts and ends it. */
import {HttpsError} from "firebase-functions/https";
import {isBlockedChat, MAX_PLAYERS, openChat, parseGame, refusal, shuffled, wrongGame, type GameDeps} from "./games";
import type {CallableRequestLike} from "./members";
import {stringList} from "./push";
import {
  goOff,
  IDLE_MS,
  joinCircle,
  leaveCircle,
  playWord,
  startRound,
  WORD_BOMB_KIND,
  type Bomb,
  type WordProblem,
} from "./wordBomb";

const ACTIONS = ["join", "leave", "start", "word", "boom"] as const;
type Action = typeof ACTIONS[number];

/** How the game stands is in its document. This only has what isn't there. */
export interface BombReply {
  /** The server's clock, which the fuse goes by. */
  now: number;
  /** Why the word wasn't taken. */
  problem?: WordProblem;
}

function parseAction(body: Record<string, unknown>): {action: Action; turn: number; word: string} {
  const {action, turn, word} = body;
  const needsTurn = action === "word" || action === "boom";
  if (!ACTIONS.includes(action as Action) || (needsTurn && !Number.isInteger(turn))
    || (action === "word" && (typeof word !== "string" || word.length > 40))) {
    throw new HttpsError("invalid-argument", "That's not how this game is played.");
  }
  return {action: action as Action, turn: turn as number, word: String(word).toLowerCase()};
}

/**
 * - join: is in from the next round on. Asking again changes nothing, and gives the time.
 * - leave: closed the game.
 * - start: starts the next round with everyone in the circle, unless one is going on.
 * - word: `word` for turn `turn`.
 * - boom: the fuse of turn `turn` has burned down. Anyone in the chat can say so. Too early, or a
 *   second time, changes nothing.
 */
export async function handlePlayWordBomb(request: CallableRequestLike, deps: GameDeps): Promise<BombReply> {
  const {uid, chatId, gameId, body} = parseGame(request);
  const {action, turn, word} = parseAction(body);
  return deps.runTransaction(async (tx) => {
    const {chat, activeIds} = await openChat(tx, chatId, uid);
    const [card, game] = await Promise.all([tx.getCard(chatId, gameId), tx.getGame(chatId, gameId)]);
    if (!card || card.deleted === true || !game) {
      throw refusal("deleted");
    }
    if (game.kind !== WORD_BOMB_KIND) {
      throw wrongGame();
    }
    if (action !== "leave" && action !== "boom" && await isBlockedChat(tx, chat)) {
      throw refusal("unavailable");
    }
    if (game.status === "finished") {
      throw refusal("ended");
    }
    const bomb = game.bomb as Bomb;
    const playerIds = stringList(game.playerIds);
    const playedIds = stringList(game.playedIds);
    const now = deps.now().getTime();
    const save = (next: Bomb, people = {playerIds, playedIds}) => tx.saveBomb(chatId, gameId, {
      bomb: next,
      ...people,
      // Before the first round, the card stays open for a day like any other.
      ...(next.round > 0 ? {finishBy: new Date(now + IDLE_MS)} : {}),
    });
    switch (action) {
    case "join":
      if (!bomb.circle.includes(uid)) {
        const isNew = !playerIds.includes(uid);
        if (isNew && playerIds.length >= MAX_PLAYERS) {
          throw refusal("full");
        }
        save(joinCircle(bomb, uid, now), {playerIds: isNew ? [...playerIds, uid] : playerIds, playedIds});
      }
      return {now};
    case "leave":
      if (bomb.circle.includes(uid)) {
        save(leaveCircle(bomb, uid, now));
      }
      return {now};
    case "start": {
      if (bomb.phase === "round") {
        return {now};
      }
      if (!bomb.circle.includes(uid)) {
        throw refusal("notJoined");
      }
      const players = shuffled(bomb.circle.filter((other) => activeIds.includes(other)), deps.random);
      const next = startRound(bomb, players, now, deps.random);
      if (!next) {
        throw refusal("needsPlayers");
      }
      save(next, {playerIds, playedIds: [...new Set([...playedIds, ...players])]});
      return {now};
    }
    case "word": {
      const next = playWord(bomb, {uid, turn, word}, activeIds, now, deps.random);
      if (typeof next === "string") {
        return {now, problem: next};
      }
      save(next);
      return {now};
    }
    case "boom": {
      const next = goOff(bomb, turn, activeIds, now, deps.random);
      if (next) {
        save(next);
      }
      return {now};
    }
    }
  });
}
