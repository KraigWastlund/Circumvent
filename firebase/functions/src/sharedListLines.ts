/**
 * Thread lines about shared lists: "Kraig created the list Groceries", "Brenda added Milk to
 * Groceries". Written here rather than by the app so they can't be forged, and so changes from
 * every app version show up.
 *
 * A list being created or deleted always gets its own line. Other changes one person makes to
 * the same list in quick succession share one line, which then says "Brenda updated Groceries".
 * sharedListLines/{chatId}_{listId} remembers each person's latest line for that. No rule
 * matches that collection, so clients can't touch it.
 */
import {Timestamp, type Firestore} from "firebase-admin/firestore";
import type {ChatPayload} from "./push";
import {eventMessageId, LIST_CHANGE_TYPE, memberLabel, SYSTEM_SENDER_ID} from "./systemMessages";

type Data = Record<string, unknown>;

/** A change joins the person's line when it comes this soon after (or before) the line's others. */
export const COMBINE_WINDOW_MS = 5 * 60 * 1000;

/** Item texts can be 500 characters; a thread line shows the start. */
const MAX_ITEM_LENGTH = 60;

/** Events remembered per line, so a redelivered one isn't taken for another change. */
const MAX_EVENT_IDS = 100;

export interface ListChange {
  kind: "created" | "deleted" | "renamed" | "added" | "checked" | "unchecked" | "removed";
  /** The item's text, or a renamed list's old name. */
  subject?: string;
  /** Who did it, when the change itself says so. The rules make sure that it's true. */
  actorId?: string;
}

function text(value: unknown): string {
  return typeof value === "string" ? value.replace(/\s+/g, " ").trim() : "";
}

function uid(value: unknown): string | undefined {
  return typeof value === "string" && value.length > 0 ? value : undefined;
}

export function listChange(before: Data | undefined, after: Data | undefined): ListChange | null {
  if (!before) {
    return after ? {kind: "created", actorId: uid(after.createdBy)} : null;
  }
  if (!after) {
    return {kind: "deleted"};
  }
  // The app can't rename lists yet.
  return text(before.title) !== text(after.title) ? {kind: "renamed", subject: text(before.title)} : null;
}

export function itemChange(before: Data | undefined, after: Data | undefined): ListChange | null {
  const subject = text((after ?? before)?.text);
  if (!before) {
    return after ? {kind: "added", subject, actorId: uid(after.addedBy)} : null;
  }
  if (!after) {
    return {kind: "removed", subject};
  }
  if ((before.done === true) === (after.done === true)) {
    return null;
  }
  return after.done === true
    ? {kind: "checked", subject, actorId: uid(after.doneBy)}
    : {kind: "unchecked", subject};
}

function shortened(value: string): string {
  const characters = [...value];
  return characters.length > MAX_ITEM_LENGTH
    ? `${characters.slice(0, MAX_ITEM_LENGTH).join("").trimEnd()}…`
    : value;
}

export function listChangeText(actor: string, change: ListChange, title: string): string {
  const list = text(title) || "a list";
  const subject = shortened(change.subject ?? "") || "an item";
  switch (change.kind) {
  case "created": return `${actor} created the list ${list}`;
  case "deleted": return `${actor} deleted the list ${list}`;
  case "renamed": return `${actor} renamed the list ${subject} to ${list}`;
  case "added": return `${actor} added ${subject} to ${list}`;
  case "checked": return `${actor} checked off ${subject} on ${list}`;
  case "unchecked": return `${actor} unchecked ${subject} on ${list}`;
  case "removed": return `${actor} removed ${subject} from ${list}`;
  }
}

export function combinedText(actor: string, title: string): string {
  return `${actor} updated ${text(title) || "a list"}`;
}

/** Someone's latest line about a list. */
export interface OpenLine {
  messageId: string;
  firstAtMs: number;
  lastAtMs: number;
  eventIds: string[];
}

/** Changes can arrive out of order, so one from just before the line's first counts as well. */
export function joinsLine(line: OpenLine, atMs: number): boolean {
  return atMs >= line.firstAtMs - COMBINE_WINDOW_MS && atMs <= line.lastAtMs + COMBINE_WINDOW_MS;
}

export interface ListEvent {
  chatId: string;
  listId: string;
  eventId: string;
  /** When the change was made. */
  time: string;
  /** Who Firestore says made it. Only believed when it's a member of the chat. */
  authId: unknown;
  change: ListChange;
  /** Only for a deleted list, whose document is gone. */
  deletedTitle?: string;
}

/** Posts the line for a change, or adds the change to the person's latest one. */
export async function postListChange(
  db: Firestore,
  event: ListEvent,
  displayNameFor: (uid: string, chat: ChatPayload | undefined) => Promise<string>,
): Promise<"posted" | "combined" | "skipped"> {
  const {chatId, listId, eventId, change} = event;
  const chatRef = db.collection("chats").doc(chatId);
  const listRef = chatRef.collection("lists").doc(listId);
  const linesRef = db.collection("sharedListLines").doc(`${chatId}_${listId}`);
  const messages = chatRef.collection("messages");

  const chat = await chatRef.get();
  if (!chat.exists) {
    return "skipped";
  }
  const memberIds: unknown = chat.get("memberIds");
  const authId = uid(event.authId);
  const actorId = change.actorId
    ?? (authId && Array.isArray(memberIds) && memberIds.includes(authId) ? authId : undefined);
  const actor = memberLabel(actorId ? await displayNameFor(actorId, chat.data()) : "");
  const atMs = Date.parse(event.time);

  return db.runTransaction(async (tx) => {
    const newRef = messages.doc(eventMessageId(LIST_CHANGE_TYPE, eventId));
    const [list, lines, existing] = await tx.getAll(listRef, linesRef, newRef);
    if (existing.exists) {
      return "skipped"; // Redelivered event.
    }
    const isOwnLine = change.kind === "created" || change.kind === "deleted";
    if (!list.exists && !isOwnLine) {
      // Deleting a list deletes its items too. That gets one line, for the list.
      return "skipped";
    }
    const title = event.deletedTitle ?? text(list.get("title"));
    const line = {
      senderId: SYSTEM_SENDER_ID,
      type: LIST_CHANGE_TYPE,
      text: listChangeText(actor, change, title),
      // Apps open this list when the line is tapped, so a deleted one is left out.
      ...(change.kind === "deleted" ? {} : {listId, listTitle: title}),
      ...(actorId ? {actorId} : {}),
      createdAt: Timestamp.fromMillis(atMs),
    };
    if (isOwnLine) {
      tx.create(newRef, line);
      if (change.kind === "deleted") {
        tx.delete(linesRef);
      }
      return "posted";
    }

    const actorKey = actorId ?? "unknown";
    const open = (lines.get("lines") as Record<string, OpenLine> | undefined)?.[actorKey];
    if (open?.eventIds.includes(eventId)) {
      return "skipped"; // Redelivered event.
    }
    if (open && joinsLine(open, atMs)) {
      tx.update(messages.doc(open.messageId), {text: combinedText(actor, title), listTitle: title});
      const joined: OpenLine = {
        messageId: open.messageId,
        firstAtMs: Math.min(open.firstAtMs, atMs),
        lastAtMs: Math.max(open.lastAtMs, atMs),
        eventIds: [...open.eventIds, eventId].slice(-MAX_EVENT_IDS),
      };
      tx.set(linesRef, {lines: {[actorKey]: joined}}, {merge: true});
      return "combined";
    }
    tx.create(newRef, line);
    const opened: OpenLine = {messageId: newRef.id, firstAtMs: atMs, lastAtMs: atMs, eventIds: [eventId]};
    tx.set(linesRef, {lines: {[actorKey]: opened}}, {merge: true});
    return "posted";
  });
}
