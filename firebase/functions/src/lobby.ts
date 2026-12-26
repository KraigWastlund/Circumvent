/**
 * The lobby of a live game, before its first round: people come in, and the host starts it.
 *
 * Only someone whose app has the button for that can be the host. Such an app says so with `lobby`
 * when it joins, and again every 15 seconds. Without anyone like that, the game starts the way it
 * did before there were hosts, so people with an older app aren't stuck.
 */

/** Someone whose app hasn't said anything for this long has left the lobby. */
export const LOBBY_MS = 40_000;

/** Whoever started the game while they are there, otherwise who came first. Null when nobody can be. */
export function hostOf(starterId: unknown, candidates: string[]): string | null {
  return candidates.find((uid) => uid === starterId) ?? candidates[0] ?? null;
}
