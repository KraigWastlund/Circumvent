/**
 * The rules and wording of Quick Draw: one person draws a secret word for 45 seconds while everyone
 * else in the chat watches and guesses. Unlike the other games it is played live, together.
 * Nothing here touches Firestore; quickDrawGame.ts has the calls.
 *
 * Nobody has to be there for a round to end: whoever is watching asks the server to go on once the
 * time is up, and the server's clock decides. A game without watchers simply waits.
 */
import {memberLabel} from "./systemMessages";

/** `kind` of a game of Quick Draw. */
export const QUICK_DRAW_KIND = "quickDraw";
/** The chat list preview of its card, and the title of a result in a 1:1 chat. */
export const QUICK_DRAW_NAME = "Doodle Guess";
export const DRAW_MS = 45_000;
/** On top of the drawing time, so the drawer's word can get to them first. */
export const LEAD_MS = 2_000;
/** How long everyone sees the word before the next round. */
export const REVEAL_MS = 6_000;
/** A guess sent in time may get here a little later. */
export const LATE_GUESS_MS = 1_000;
/** A game has this many rounds, or one for each player when there are more. */
export const MIN_ROUNDS = 10;
/** Someone counts as watching for this long after their app last said so. It does every 15 seconds. */
export const WATCHING_MS = 40_000;
/** A game that has begun ends this long after its last round began. */
export const IDLE_MS = 60 * 60 * 1000;
export const MAX_GUESS_LENGTH = 40;

const WIN_POINTS = 50;
const SPEED_POINTS = 50;
const STREAK_POINTS = 10;
const MAX_STREAK_POINTS = 50;

/** `live` in the game's document: everything the whole chat may see. Times are in milliseconds here. */
export interface LiveState {
  /** "waiting" in the lobby, and later while fewer than two people watch. */
  phase: "waiting" | "drawing" | "reveal";
  /** 1 for the first; 0 before it. */
  round: number;
  /** How many there will be. */
  rounds: number;
  /** Everyone's points so far. Someone without any may be missing. */
  scores: Record<string, number>;
  /** How many rounds in a row each person guessed. Rounds they drew don't count either way. */
  streaks: Record<string, number>;
  /** Only while drawing and in the reveal, as are the next two. */
  drawerId?: string;
  endsAt?: number;
  /** How many letters each word has, such as [3, 3] for "hot dog". */
  lengths?: number[];
  /** The rest is only there in the reveal. */
  word?: string;
  /** Missing when nobody guessed it. */
  winnerId?: string;
  /** What this round brought the winner and the drawer. */
  points?: Record<string, number>;
  /** Only before the first round, once someone has joined. */
  lobby?: DrawLobby;
}

/** Who is waiting for the game to begin. */
export interface DrawLobby {
  /** Who starts it. Null when nobody's app can: then it begins with the second person. */
  host: string | null;
  /** Everyone who is there, in the order they came. */
  here: string[];
  /** Those of them whose app has the host's button. See lobby.ts. */
  hosts: string[];
}

export const NEW_LIVE: LiveState = {phase: "waiting", round: 0, rounds: MIN_ROUNDS, scores: {}, streaks: {}};

/** What only the server knows. `drewIn` has the last round each person drew in. */
export interface DrawSecrets {
  word?: string;
  drewIn: Record<string, number>;
}

/**
 * Who draws next: someone watching who hasn't drawn yet, or whose turn was longest ago. People
 * who joined earlier go first. That way someone who comes in late draws soon.
 */
export function nextDrawer(playerIds: string[], watching: string[], drewIn: Record<string, number>): string {
  const candidates = playerIds.filter((uid) => watching.includes(uid));
  return candidates.reduce((best, uid) => ((drewIn[uid] ?? 0) < (drewIn[best] ?? 0) ? uid : best));
}

export function newRound(live: LiveState, drawerId: string, word: string, playerCount: number, now: number): LiveState {
  const {round, scores, streaks} = live;
  return {
    phase: "drawing",
    round: round + 1,
    rounds: Math.max(MIN_ROUNDS, playerCount),
    scores,
    streaks,
    drawerId,
    endsAt: now + LEAD_MS + DRAW_MS,
    lengths: word.split(" ").map((part) => part.length),
  };
}

/** The points for a right guess: 50, up to 50 more for speed, and 10 for each round won just before, up to 50. */
export function guessPoints(msLeft: number, streak: number): {guesser: number; drawer: number} {
  const speed = Math.round(SPEED_POINTS * Math.min(1, Math.max(0, msLeft / DRAW_MS)));
  return {guesser: WIN_POINTS + speed + Math.min(MAX_STREAK_POINTS, STREAK_POINTS * streak), drawer: speed};
}

/** The end of a round. Without a winner nobody gets anything, and every streak but the drawer's ends. */
export function revealed(live: LiveState, word: string, now: number, winnerId?: string): LiveState {
  const {round, rounds, scores, streaks, drawerId, endsAt = now, lengths = []} = live;
  const streak = winnerId ? streaks[winnerId] ?? 0 : 0;
  const gained = guessPoints(endsAt - now, streak);
  // There is no drawer any more when they just deleted their account.
  const points: Record<string, number> = winnerId
    ? {[winnerId]: gained.guesser, ...(drawerId ? {[drawerId]: gained.drawer} : {})}
    : {};
  const totals = {...scores};
  for (const [uid, value] of Object.entries(points)) {
    totals[uid] = (totals[uid] ?? 0) + value;
  }
  return {
    phase: "reveal",
    round,
    rounds,
    scores: totals,
    streaks: {
      ...(drawerId && streaks[drawerId] ? {[drawerId]: streaks[drawerId]} : {}),
      ...(winnerId ? {[winnerId]: streak + 1} : {}),
    },
    ...(drawerId ? {drawerId} : {}),
    endsAt: now + REVEAL_MS,
    lengths,
    word,
    ...(winnerId ? {winnerId} : {}),
    points,
  };
}

/** Until enough people are back. */
export function paused({round, rounds, scores, streaks}: LiveState): LiveState {
  return {phase: "waiting", round, rounds, scores, streaks};
}

function plain(text: string): string {
  return text.normalize("NFD").toLowerCase().replace(/[^a-z0-9]/g, "");
}

/** Capitals, spaces and punctuation don't matter, and neither does an s at the end. */
export function isRightGuess(guess: string, word: string): boolean {
  const singular = (text: string) => plain(text).replace(/s$/, "");
  return singular(guess) !== "" && singular(guess) === singular(word);
}

/** Everyone with the most points. Nobody when all have none. Keep the same as in the apps. */
export function drawWinnersOf(playedIds: string[], scores: Record<string, number>): string[] {
  const best = Math.max(0, ...playedIds.map((uid) => scores[uid] ?? 0));
  return best === 0 ? [] : playedIds.filter((uid) => scores[uid] === best);
}

/** "Logan won Doodle Guess with 340 points". An unknown name is "". */
export function drawResultText(winnerNames: string[], score: number): string {
  const names = winnerNames.map(memberLabel);
  if (names.length === 0) {
    return "Doodle Guess ended without a winner";
  }
  return names.length > 1
    ? `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]} tied at Doodle Guess with ${score} points`
    : `${names[0]} won Doodle Guess with ${score} points`;
}

/** What app versions from before Quick Draw show. */
export function drawCardText(starterName: string): string {
  return `${memberLabel(starterName)} started Doodle Guess. Update Yak Yak to play.`;
}
