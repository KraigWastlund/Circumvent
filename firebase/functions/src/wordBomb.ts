/**
 * The rules and wording of Word Bomb: a bomb goes around a circle of players, and whoever has it
 * needs a word with the given letters in it before the fuse burns down. Unlike the other games
 * everyone plays at the same time, so the whole state (`Bomb`) is in the game's document, which
 * the apps listen to. wordBombPlay.ts changes it for them.
 *
 * Nothing runs on the server between calls. Once a fuse has burned down, any app that shows the
 * game says so ("boom"), and the server checks that against its own clock. With nobody there,
 * the game simply stands still.
 *
 * The host starts the first round (see lobby.ts), and anyone in the circle the ones after it.
 */
import {hostOf, LOBBY_MS} from "./lobby";
import {memberLabel} from "./systemMessages";
import {isDictionaryWord} from "./wordHunt";

/** `kind` of a game of Word Bomb. */
export const WORD_BOMB_KIND = "wordBomb";
/** The chat list preview of its card. */
export const WORD_BOMB_NAME = "Word Fuse";
export const LIVES = 3;
export const MIN_PLAYERS = 2;
/** The first fuse of a round. Each word makes the next one shorter. */
export const LONGEST_FUSE_MS = 15_000;
export const SHORTEST_FUSE_MS = 7_000;
const FUSE_STEP_MS = 400;
/** For someone who closed the game in the middle of a round, so the others don't wait long. */
export const AWAY_FUSE_MS = 4_000;
/** Before the first fuse of a round is lit. */
export const COUNTDOWN_MS = 3_000;
/** To see the bomb go off before the next fuse is lit. */
export const BOOM_PAUSE_MS = 2_000;
/** For the word to get to the next player. */
const PASS_PAUSE_MS = 300;
/** How late a word may get here, and how long everyone waits before the bomb goes off. */
export const GRACE_MS = 1_000;
/** A round gets harder after this many words, and once more after twice as many. */
export const WORDS_PER_LEVEL = 6;
/** Asking for a new game while one was used this recently gives that one, so a chat plays together. */
export const LIVE_MS = 10 * 60_000;
/** A game that was played ends this long after the last thing that happened in it. */
export const IDLE_MS = 60 * 60_000;
const MIN_WORD_LENGTH = 3;

/** Letters that are in at least 200 words each, easiest level first. */
export const COMBOS = [
  ("er in te re at on en st al le is li an ne ra ar se or ro co de la ca ta di me ma ch sh th ou pe tr "
    + "br pl ing ed to he el mi ha po").split(" "),
  ("ba ck ke gi sp fi um bo gr ep vi ze cu mp tt dr ef fu ib pp mu ob wi oa oo gu pu ist ine est ver per "
    + "con all ate ion ter ive ent ant ica ble pre tri dis pro int tra out ish").split(" "),
  ("tion ation ment ight able ness ence ance ture ound ious inter under over anti graph cate stri ft ox "
    + "ks ey ky wn aw nk igh unc ful ber eat ght cen phi rou").split(" "),
];

/** The last thing that happened. */
export type BombEvent = {kind: "word"; uid: string; word: string} | {kind: "boom"; uid: string; combo: string};

/** Times are in milliseconds since 1970, on the server's clock. */
export interface Bomb {
  /** "waiting" before the first round and between rounds. */
  phase: "waiting" | "round";
  /** 0 before the first one. */
  round: number;
  /** Who has the game open and is in the next round. */
  circle: string[];
  /** Everyone in this round, or in the last one, in the order the bomb goes around. */
  players: string[];
  /** Of each player. 0 is out. */
  lives: Record<string, number>;
  /** Goes up with everything that happens to the bomb, and never down. */
  turn: number;
  /** Who has the bomb. Null while waiting, and so are the letters. */
  turnUid: string | null;
  combo: string | null;
  /** When the fuse is lit, and when it has burned down. */
  startsAt: number;
  endsAt: number;
  /** All words of the round, oldest first. */
  usedWords: string[];
  /** Who found a word this round. */
  heard: string[];
  last: BombEvent | null;
  /** Of the last round. */
  winner: string | null;
  /** How many rounds everyone has won. */
  wins: Record<string, number>;
  activeAt: number;
  /** Who starts the first round, and only before it. Null or missing: anyone in the circle. */
  host?: string | null;
  /** Only before the first round: when each app that has the lobby last said it is there. */
  seen?: Record<string, number>;
}

/** Why a word wasn't taken. The bomb stays where it is. */
export type WordProblem = "missesCombo" | "usedWord" | "notAWord" | "tooLate";

export function newBomb(now: number): Bomb {
  return {
    phase: "waiting", round: 0, circle: [], players: [], lives: {}, turn: 0, turnUid: null, combo: null,
    startsAt: 0, endsAt: 0, usedWords: [], heard: [], last: null, winner: null, wins: {}, activeAt: now,
  };
}

/** How long the fuse is after this many words in a round. */
export function fuseMs(words: number): number {
  return Math.max(SHORTEST_FUSE_MS, LONGEST_FUSE_MS - words * FUSE_STEP_MS);
}

/** Letters for the next player, never the same twice in a row. */
export function nextCombo(words: number, previous: string | null, random: () => number): string {
  const level = COMBOS[Math.min(Math.floor(words / WORDS_PER_LEVEL), COMBOS.length - 1)];
  const others = level.filter((combo) => combo !== previous);
  return others[Math.floor(random() * others.length)];
}

export function joinCircle(bomb: Bomb, uid: string, now: number): Bomb {
  return {...bomb, circle: [...bomb.circle, uid], activeAt: now};
}

/** Takes someone out of the next round. In this one they still have their lives, with a short fuse. */
export function leaveCircle(bomb: Bomb, uid: string, now: number): Bomb {
  const circle = bomb.circle.filter((other) => other !== uid);
  return bomb.turnUid === uid
    ? {...bomb, circle, endsAt: Math.min(bomb.endsAt, Math.max(now, bomb.startsAt) + AWAY_FUSE_MS)}
    : {...bomb, circle};
}

/** Someone's app says it is there, and that it knows about hosts. */
export function seeInLobby(bomb: Bomb, uid: string, now: number): Bomb {
  return bomb.round > 0 ? bomb : {...bomb, seen: {...bomb.seen, [uid]: now}, activeAt: now};
}

/**
 * Before the first round, says who the host is, and takes out whose app was closed without a word:
 * nobody should wait for them. An app that is still open joins again. After that there is no host.
 */
export function withHost(bomb: Bomb, starterId: unknown, now: number): Bomb {
  const {host: _host, seen = {}, ...rest} = bomb;
  if (bomb.round > 0) {
    return rest;
  }
  const circle = bomb.circle.filter((uid) => !(uid in seen) || seen[uid] > now - LOBBY_MS);
  const here = circle.filter((uid) => uid in seen);
  return {...rest, circle, host: hostOf(starterId, here), seen: Object.fromEntries(here.map((uid) => [uid, seen[uid]]))};
}

/** Undefined with too few people. `players` is in the order the bomb goes around. */
export function startRound(bomb: Bomb, players: string[], now: number, random: () => number): Bomb | undefined {
  if (players.length < MIN_PLAYERS) {
    return undefined;
  }
  const startsAt = now + COUNTDOWN_MS;
  return {
    ...bomb,
    phase: "round",
    round: bomb.round + 1,
    players,
    lives: Object.fromEntries(players.map((uid) => [uid, LIVES])),
    turn: bomb.turn + 1,
    turnUid: players[0],
    combo: nextCombo(0, null, random),
    startsAt,
    endsAt: startsAt + fuseMs(0),
    usedWords: [],
    heard: [],
    last: null,
    winner: null,
    activeAt: now,
  };
}

/** Gives the bomb to the next one who is still in, or ends the round with the last one. */
function passOn(bomb: Bomb, activeIds: string[], now: number, pause: number, random: () => number): Bomb {
  const {players} = bomb;
  // Also takes out who left the chat.
  const lives = Object.fromEntries(players.map((uid) => [uid, activeIds.includes(uid) ? bomb.lives[uid] : 0]));
  const alive = players.filter((uid) => lives[uid] > 0);
  const next = {...bomb, lives, turn: bomb.turn + 1, activeAt: now};
  if (alive.length <= 1) {
    const winner = alive[0] ?? null;
    return {
      ...next,
      phase: "waiting",
      turnUid: null,
      combo: null,
      winner,
      wins: winner ? {...bomb.wins, [winner]: (bomb.wins[winner] ?? 0) + 1} : bomb.wins,
      // Whoever didn't find a single word may have put the phone away. An app that is still open joins again.
      circle: bomb.circle.filter((uid) => !players.includes(uid) || bomb.heard.includes(uid)),
    };
  }
  const from = players.indexOf(bomb.turnUid ?? "");
  const turnUid = players.map((_, step) => players[(from + 1 + step) % players.length]).find((uid) => lives[uid] > 0)!;
  const words = bomb.usedWords.length;
  const startsAt = now + pause;
  return {
    ...next,
    turnUid,
    combo: nextCombo(words, bomb.combo, random),
    startsAt,
    endsAt: startsAt + (bomb.circle.includes(turnUid) ? fuseMs(words) : AWAY_FUSE_MS),
  };
}

/** Undefined when the word is good. */
export function problemWith(bomb: Bomb, word: string): WordProblem | undefined {
  if (!word.includes(bomb.combo ?? "")) {
    return "missesCombo";
  }
  if (bomb.usedWords.includes(word)) {
    return "usedWord";
  }
  return word.length >= MIN_WORD_LENGTH && isDictionaryWord(word) ? undefined : "notAWord";
}

/** What becomes of a word in lowercase that `uid` sent for turn `turn`. */
export function playWord(
  bomb: Bomb,
  {uid, turn, word}: {uid: string; turn: number; word: string},
  activeIds: string[],
  now: number,
  random: () => number,
): Bomb | WordProblem {
  if (bomb.phase !== "round" || bomb.turn !== turn || bomb.turnUid !== uid || now > bomb.endsAt + GRACE_MS) {
    return "tooLate";
  }
  const problem = problemWith(bomb, word);
  if (problem) {
    return problem;
  }
  const found = {
    ...bomb,
    usedWords: [...bomb.usedWords, word],
    heard: bomb.heard.includes(uid) ? bomb.heard : [...bomb.heard, uid],
    last: {kind: "word" as const, uid, word},
  };
  return passOn(found, activeIds, now, PASS_PAUSE_MS, random);
}

/** Undefined when the fuse of that turn is still burning, or the turn is over. */
export function goOff(bomb: Bomb, turn: number, activeIds: string[], now: number, random: () => number): Bomb | undefined {
  const {phase, turnUid, combo} = bomb;
  if (phase !== "round" || bomb.turn !== turn || turnUid === null || combo === null || now < bomb.endsAt + GRACE_MS) {
    return undefined;
  }
  const hit = {
    ...bomb,
    lives: {...bomb.lives, [turnUid]: bomb.lives[turnUid] - 1},
    last: {kind: "boom" as const, uid: turnUid, combo},
  };
  return passOn(hit, activeIds, now, BOOM_PAUSE_MS, random);
}

/** The game without any trace of someone who deleted their account. The others play on. */
export function withoutPerson(bomb: Bomb, uid: string, now: number, random: () => number): Bomb {
  const without = (map: Record<string, number>) => Object.fromEntries(Object.entries(map).filter(([other]) => other !== uid));
  const others = bomb.players.filter((other) => other !== uid);
  const isOver = others.filter((other) => bomb.lives[other] > 0).length <= 1;
  const left = bomb.phase === "round" && bomb.players.includes(uid) && (bomb.turnUid === uid || isOver)
    ? passOn(bomb, others, now, PASS_PAUSE_MS, random)
    : bomb;
  return {
    ...left,
    circle: left.circle.filter((other) => other !== uid),
    players: others,
    lives: without(left.lives),
    heard: left.heard.filter((other) => other !== uid),
    last: left.last?.uid === uid ? null : left.last,
    winner: left.winner === uid ? null : left.winner,
    wins: without(left.wins),
    // Someone else becomes the host the next time an app says it is there.
    ...(left.host === uid ? {host: null} : {}),
    ...(left.seen ? {seen: without(left.seen)} : {}),
  };
}

/** Whether a game is being played, or people may still be gathering for it. */
export function isLive(bomb: Bomb, now: number): boolean {
  return now - bomb.activeAt < LIVE_MS;
}

/** What app versions from before Word Bomb show. */
export function bombCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Word Fuse. Update Yak Yak to play.`;
}
