/**
 * Birthdays and events people keep on their own profile: users/{uid}/events documents with a
 * sharedWith list, the chats that person chose to share the entry with, one by one.
 *
 * Members of those chats can't read that document, which would also tell them about the other
 * chats. They see a copy in chats/{chatId}/events that only this code writes. Copies have no
 * remindAt: the reminder is sent once, for the original, so nobody in two of the chats gets
 * it twice.
 */
import {FieldValue, type Firestore} from "firebase-admin/firestore";
import {parseEvent} from "./events";
import {isValidDocId} from "./members";
import {stringList} from "./push";

/** Same limit as in the Firestore rules. */
export const MAX_SHARED_CHATS = 100;

const COPIED_FIELDS = ["kind", "title", "date", "time", "timeZone", "reminder", "createdAt", "updatedAt"];

type Data = Record<string, unknown>;

/** The chats an entry is shared with. Empty for anything that isn't a profile entry. */
export function sharedChatIds(data: Data | undefined): string[] {
  const ids = stringList(data?.sharedWith).filter((id) => isValidDocId(id, 300));
  return [...new Set(ids)].slice(0, MAX_SHARED_CHATS);
}

/** Same id in every chat, so the app can show an entry once. */
export function profileCopyId(uid: string, eventId: string): string {
  return `profile_${uid}_${eventId}`;
}

/** False for private events, and when only the next reminder moved. */
export function affectsCopies(before: Data | undefined, after: Data | undefined): boolean {
  if (sharedChatIds(before).length === 0 && sharedChatIds(after).length === 0) {
    return false;
  }
  const relevant = (data: Data | undefined) => JSON.stringify([
    ...["kind", "title", "date", "time", "timeZone", "reminder"].map((field) => data?.[field] ?? null),
    sharedChatIds(data),
  ]);
  return relevant(before) !== relevant(after);
}

/** Who left or was removed in a chat update. */
export function removedMemberIds(before: Data | undefined, after: Data | undefined): string[] {
  if (!before || !after) {
    return [];
  }
  const remaining = stringList(after.memberIds);
  return stringList(before.memberIds).filter((uid) => !remaining.includes(uid));
}

/**
 * Makes the copies match the original as it is now, whatever order the changes arrive in.
 * `formerChatIds` are chats it was shared with before. A chat its owner isn't in, or a 1:1
 * chat where one person blocked the other, is taken off the list.
 */
export async function syncProfileEvent(
  db: Firestore,
  uid: string,
  eventId: string,
  formerChatIds: string[],
): Promise<void> {
  const ref = db.collection("users").doc(uid).collection("events").doc(eventId);
  await db.runTransaction(async (tx) => {
    const data = (await tx.get(ref)).data();
    const wanted = sharedChatIds(data);
    const chatIds = [...new Set([...wanted, ...formerChatIds])];
    if (chatIds.length === 0) {
      return;
    }
    const chatRefs = chatIds.map((id) => db.collection("chats").doc(id));
    const chats = await tx.getAll(...chatRefs);
    const copies = await tx.getAll(
      ...chatRefs.map((chat) => chat.collection("events").doc(profileCopyId(uid, eventId))),
    );

    const oneToOne = chats.filter((chat) => chat.exists && chat.get("isGroup") !== true);
    const people = [...new Set([uid, ...oneToOne.flatMap((chat) => stringList(chat.get("memberIds")))])];
    const blocks = new Map((await tx.getAll(...people.map((person) => db.collection("blocks").doc(person))))
      .map((doc) => [doc.id, stringList(doc.get("uids"))]));
    const isBlocked = (a: string, b: string) => Boolean(blocks.get(a)?.includes(b) || blocks.get(b)?.includes(a));

    const isValid = parseEvent(data) !== undefined;
    const unavailable: string[] = [];
    chats.forEach((chat, index) => {
      const memberIds = stringList(chat.get("memberIds"));
      const canShare = memberIds.includes(uid)
        && (chat.get("isGroup") === true || !memberIds.some((member) => isBlocked(uid, member)));
      const isWanted = wanted.includes(chat.id);
      const copy = copies[index];
      if (data && isValid && isWanted && canShare) {
        const fields = COPIED_FIELDS.filter((field) => data[field] !== undefined);
        tx.set(copy.ref, {
          ...Object.fromEntries(fields.map((field) => [field, data[field]])),
          createdBy: uid,
          profileOwner: uid,
        });
      } else if (copy.get("profileOwner") === uid) {
        tx.delete(copy.ref);
      }
      if (isWanted && !canShare) {
        unavailable.push(chat.id);
      }
    });
    if (unavailable.length > 0) {
      tx.update(ref, {sharedWith: FieldValue.arrayRemove(...unavailable)});
    }
  });
}

/**
 * For someone who left a chat: they have to choose to share with it again if they come back.
 * Changing the originals makes syncProfileEvent delete the copies.
 */
export async function stopSharingWithChat(db: Firestore, uid: string, chatId: string): Promise<void> {
  const shared = await db.collection("users").doc(uid).collection("events")
    .where("sharedWith", "array-contains", chatId).get();
  await Promise.all(shared.docs.map((doc) => doc.ref.update({sharedWith: FieldValue.arrayRemove(chatId)})));
}
