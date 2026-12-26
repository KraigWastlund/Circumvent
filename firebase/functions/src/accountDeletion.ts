/**
 * Deletes the caller's account. The order matters:
 *
 * 1. The identity documents go in one atomic batch, so the person is either fully there
 *    or can't be found by anyone. The same batch leaves a deletedAccounts/{uid} marker,
 *    which stops another signed-in device from recreating the profile and tells the app
 *    to offer to finish if a later step fails.
 * 2. Chats come after that, when nobody can add the person to a group any more.
 * 3. Games come after the chats, so that a failure there can't keep the person in their
 *    groups. The marker already stops them from taking a new place or sending answers.
 * 4. The sign-in account goes last. While it exists the person can sign in and try again.
 *
 * Every step can be repeated, so a retry simply runs all of them again.
 *
 * Messages and photos already sent are not touched.
 */
import type {Auth} from "firebase-admin/auth";
import {
  FieldPath,
  FieldValue,
  Timestamp,
  type DocumentReference,
  type Firestore,
  type Transaction,
} from "firebase-admin/firestore";
import {HttpsError} from "firebase-functions/https";
import {gameSecretsId} from "./games";
import {LINKS_KIND} from "./links";
import {QUICK_DRAW_KIND, type DrawLobby} from "./quickDraw";
import {SPRINT_KIND} from "./sprint2048";
import {SUDOKU_KIND} from "./sudokuMini";
import {withoutPerson, WORD_BOMB_KIND, type Bomb} from "./wordBomb";
import {WORD_GUESS_KIND} from "./wordGuess";
import {WORD_HUNT_KIND} from "./wordHunt";
import {requireAuthUid, type CallableRequestLike} from "./members";

/**
 * Goes into memberPhones in the person's 1:1 chats, which keep both members. App builds up
 * to 15 that find no profile show this entry as the chat's title.
 */
export const DELETED_ACCOUNT_LABEL = "Deleted account";

export type DeletionStep = "identity" | "files" | "chats" | "games" | "signIn";

export interface AccountDeletionDeps {
  deleteIdentity(uid: string): Promise<void>;
  /** Their profile photo and the alert sounds they made. */
  deleteOwnFiles(uid: string): Promise<void>;
  leaveChats(uid: string): Promise<void>;
  leaveGames(uid: string): Promise<void>;
  deleteSignIn(uid: string): Promise<void>;
  onStepFailed(uid: string, step: DeletionStep, error: unknown): void;
}

export async function handleDeleteMyAccount(
  request: CallableRequestLike,
  deps: AccountDeletionDeps,
): Promise<{deleted: true}> {
  // Only ever the caller: nothing in the request data is read.
  const uid = requireAuthUid(request);
  const steps: Array<[DeletionStep, (uid: string) => Promise<void>]> = [
    ["identity", deps.deleteIdentity],
    ["files", deps.deleteOwnFiles],
    ["chats", deps.leaveChats],
    ["games", deps.leaveGames],
    ["signIn", deps.deleteSignIn],
  ];
  for (const [step, run] of steps) {
    try {
      await run(uid);
    } catch (error) {
      deps.onStepFailed(uid, step, error);
      throw new HttpsError("internal", "Your account wasn't completely deleted. Try again.");
    }
  }
  return {deleted: true};
}

export async function deleteIdentity(db: Firestore, uid: string): Promise<void> {
  // By uid, not by the number in the profile, which a retry can't read any more.
  const phones = await db.collection("phoneNumbers").where("uid", "==", uid).get();
  const batch = db.batch();
  batch.set(db.collection("deletedAccounts").doc(uid), {deletedAt: FieldValue.serverTimestamp()});
  phones.docs.forEach((phone) => batch.delete(phone.ref));
  batch.delete(db.collection("publicProfiles").doc(uid));
  batch.delete(db.collection("users").doc(uid)); // Holds the push tokens.
  batch.delete(db.collection("alertSoundSettings").doc(uid));
  batch.delete(db.collection("complimentaryPlus").doc(uid));
  batch.delete(db.collection("searchRateLimits").doc(uid));
  batch.delete(db.collection("reportRateLimits").doc(uid));
  batch.delete(db.collection("inviteRateLimits").doc(uid));
  batch.delete(db.collection("gameRateLimits").doc(uid));
  // Who they blocked. blockedBy/{uid} stays: it also holds back a device still signed in.
  batch.delete(db.collection("blocks").doc(uid));
  await batch.commit();
  // Birthdays and events they kept to themselves, their bookmarks and pinned chats. After the marker, which stops another
  // signed-in device from adding more. Not in the batch, which holds only 500 writes.
  await db.recursiveDelete(db.collection("users").doc(uid).collection("events"));
  await db.recursiveDelete(db.collection("users").doc(uid).collection("bookmarks"));
  await db.recursiveDelete(db.collection("users").doc(uid).collection("settings"));
}

/**
 * Takes the person out of every group, their phone number out of 1:1 chats, and deletes
 * their unanswered group invites and requests to join. Also removes the names they chose for
 * single chats. Leaves updatedAt alone so chats don't jump up in other people's lists.
 */
export async function leaveChats(db: Firestore, uid: string): Promise<void> {
  const chats = await db.collection("chats").where("memberIds", "array-contains", uid).get();
  const chatName = new FieldPath("memberDisplayNames", uid);
  // Also in groups they left before, where their messages still show it.
  const named = await db.collection("chats").orderBy(chatName).get();
  const current = new Set(chats.docs.map((chat) => chat.id));
  const invites = await db.collectionGroup("invites").where("uid", "==", uid).get();
  const requests = await db.collectionGroup("joinRequests").where("uid", "==", uid).get();
  const phone = new FieldPath("memberPhones", uid);
  const typing = new FieldPath("typingAt", uid);
  const writer = db.bulkWriter();
  const namedBefore = named.docs.filter((chat) => !current.has(chat.id));
  const writes = [...[...invites.docs, ...requests.docs].map((doc) => writer.delete(doc.ref)),
    ...chats.docs.map((chat) => writer.delete(chat.ref.collection("typing").doc(uid))),
    ...namedBefore.map((chat) => writer.update(chat.ref, chatName, FieldValue.delete())), ...chats.docs.map((chat) => (
    chat.get("isGroup") === true
      ? writer.update(
        chat.ref,
        "memberIds", FieldValue.arrayRemove(uid),
        phone, FieldValue.delete(),
        typing, FieldValue.delete(),
        new FieldPath("lastReadAt", uid), FieldValue.delete(),
        new FieldPath("mutedBy", uid), FieldValue.delete(),
        new FieldPath("markedUnreadAt", uid), FieldValue.delete(),
        new FieldPath("hiddenAt", uid), FieldValue.delete(),
        chatName, FieldValue.delete(),
      )
      : writer.update(
        chat.ref, phone, DELETED_ACCOUNT_LABEL, typing, FieldValue.delete(), chatName, FieldValue.delete(),
      )
  ))];
  // allSettled first, so no write is left unhandled when one of them fails.
  const results = Promise.allSettled(writes);
  await writer.close();
  const failed = (await results).find((result) => result.status === "rejected");
  if (failed) {
    throw failed.reason;
  }
}

/** For each kind of game but Trivia and Gem Blitz, the maps by person in its results and its secrets. */
const FIELDS_BY_PERSON: Record<string, [string[], string[]]> = {
  [WORD_GUESS_KIND]: [["patterns"], ["guesses"]],
  [WORD_HUNT_KIND]: [["scores", "bestWords"], ["words", "startedAt"]],
  [LINKS_KIND]: [["patterns", "seconds"], ["guesses", "startedAt"]],
  [SPRINT_KIND]: [["scores", "topTiles"], ["startedAt"]],
  [SUDOKU_KIND]: [["seconds", "mistakes", "hints"], ["startedAt"]],
  [QUICK_DRAW_KIND]: [["scores"], ["drewIn"]],
};

/** Takes the person out of what everyone sees of a game of Quick Draw. Their round ends when they draw. */
function leaveQuickDraw(tx: Transaction, ref: DocumentReference, uid: string, live: Record<string, unknown>): void {
  for (const field of ["scores", "streaks", "points"].filter((name) => name in live)) {
    tx.update(ref, new FieldPath("live", field, uid), FieldValue.delete());
  }
  if (live.drawerId === uid) {
    tx.update(ref, {"live.drawerId": FieldValue.delete(), "live.endsAt": Timestamp.now()});
  }
  const lobby = live.lobby as DrawLobby | undefined;
  if (lobby) {
    // Someone else becomes the host the next time an app says it is there.
    tx.update(ref, {
      "live.lobby": {
        host: lobby.host === uid ? null : lobby.host,
        here: lobby.here.filter((other) => other !== uid),
        hosts: lobby.hosts.filter((other) => other !== uid),
      },
    });
  }
  if (live.winnerId === uid) {
    tx.update(ref, {"live.winnerId": FieldValue.delete()});
  }
}

/**
 * Removes the person's place, score and answers, guesses or words from every game, including those in chats they
 * left. That frees their place in an open game. The winner isn't stored, so it changes with the
 * scores.
 */
export async function leaveGames(db: Firestore, uid: string): Promise<void> {
  const games = await db.collectionGroup("games").where("playerIds", "array-contains", uid).get();
  for (const {ref} of games.docs) {
    const resultsRef = ref.collection("results").doc("current");
    const secretsRef = db.collection("gameSecrets").doc(gameSecretsId(ref.parent.parent?.id ?? "", ref.id));
    await db.runTransaction(async (tx) => {
      // Read first, so this takes turns with someone else's answers to the same game.
      const [game, results, secrets] = await tx.getAll(ref, resultsRef, secretsRef);
      const kind = game.get("kind");
      if (kind === WORD_BOMB_KIND) {
        const bomb = withoutPerson(game.get("bomb") as Bomb, uid, Date.now(), Math.random);
        tx.update(ref, {bomb, playerIds: FieldValue.arrayRemove(uid), playedIds: FieldValue.arrayRemove(uid)});
        return;
      }
      const [inResults, inSecrets] = FIELDS_BY_PERSON[kind] ?? [["scores"], ["picks"]];
      if (game.exists) {
        tx.update(ref, {playerIds: FieldValue.arrayRemove(uid), playedIds: FieldValue.arrayRemove(uid)});
        if (kind === QUICK_DRAW_KIND) {
          leaveQuickDraw(tx, ref, uid, game.get("live"));
        }
      }
      if (results.exists) {
        inResults.forEach((field) => tx.update(resultsRef, new FieldPath(field, uid), FieldValue.delete()));
      }
      if (secrets.exists) {
        inSecrets.forEach((field) => tx.update(secretsRef, new FieldPath(field, uid), FieldValue.delete()));
      }
    });
    // After it, so a guess that was just being judged is deleted too.
    const signals = ref.collection("voiceSignals");
    const theirs = await Promise.all([
      ref.collection("guesses").where("uid", "==", uid).get(),
      signals.where("from", "==", uid).get(),
      signals.where("to", "==", uid).get(),
    ]);
    await Promise.all([
      ...["watching", "voice", "drafts"].map((name) => ref.collection(name).doc(uid).delete()),
      ...theirs.flatMap(({docs}) => docs).map((doc) => doc.ref.delete()),
    ]);
  }
}

export async function deleteSignIn(auth: Pick<Auth, "deleteUser">, uid: string): Promise<void> {
  try {
    await auth.deleteUser(uid);
  } catch (error) {
    if ((error as {code?: unknown}).code !== "auth/user-not-found") {
      throw error;
    }
    // Already deleted by an earlier try whose answer never reached the app.
  }
}
