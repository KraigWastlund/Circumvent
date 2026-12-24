/** Message type of the "Kraig added Logan" thread line. Only the server can write it. */
export const MEMBER_ADDED_TYPE = "memberAdded";

/** Message type of thread lines about shared lists. See sharedListLines.ts. */
export const LIST_CHANGE_TYPE = "listChange";

/**
 * senderId of server-written messages. Deliberately not a real uid: the rules let a
 * message's sender delete it, and nobody may delete a system message.
 */
export const SYSTEM_SENDER_ID = "system";

export interface MembershipSnapshot {
  memberIds?: unknown;
  isGroup?: unknown;
}

export interface MemberAddition {
  addedIds: string[];
  /** Who added them, or null when that can't be established. */
  actorId: string | null;
}

export function isSystemMessageType(type: unknown): boolean {
  return type === MEMBER_ADDED_TYPE || type === LIST_CHANGE_TYPE;
}

function uidList(value: unknown): string[] {
  return Array.isArray(value)
    ? [...new Set(value.filter((uid): uid is string => typeof uid === "string" && uid.length > 0))]
    : [];
}

/**
 * Members a chat update added, or null when it added nobody (typing, read markers,
 * new messages, someone leaving...).
 *
 * `authId` is the principal Firestore reports for the write. It is only believed when it
 * is someone who already was a member, the only people the rules allow to add others.
 * Anything else (console edit, Admin SDK, emulator placeholder) means "unknown".
 */
export function memberAddition(
  before: MembershipSnapshot | undefined,
  after: MembershipSnapshot | undefined,
  authId: unknown,
): MemberAddition | null {
  if (!before || !after || after.isGroup !== true) {
    return null;
  }
  const previousIds = uidList(before.memberIds);
  const addedIds = uidList(after.memberIds).filter((uid) => !previousIds.includes(uid));
  if (addedIds.length === 0) {
    return null;
  }
  const actorId = typeof authId === "string" && previousIds.includes(authId) ? authId : null;
  return {addedIds, actorId};
}

/**
 * Who invited someone who joined through respondToGroupInvite. That write is made by the
 * server, so Firestore reports a service account rather than a person.
 *
 * The record and the chat's updatedAt get the same commit time, so a record left over
 * from an earlier add of the same person never matches.
 */
export function recordedActor(record: Record<string, unknown> | undefined, chatUpdatedAt: unknown): string | null {
  const addedAt = record?.addedAt as {isEqual?: (other: unknown) => boolean} | null | undefined;
  if (typeof record?.actorId !== "string" || !chatUpdatedAt || typeof addedAt?.isEqual !== "function") {
    return null;
  }
  return addedAt.isEqual(chatUpdatedAt) ? record.actorId : null;
}

/** Display name on a single line, else "Someone". Never a phone number: those are private. */
export function memberLabel(displayName: unknown): string {
  const label = typeof displayName === "string" ? displayName.replace(/\s+/g, " ").trim() : "";
  return label.length > 0 ? label : "Someone";
}

/** "Kraig added Logan", or "Logan was added" when it isn't known who did it. */
export function memberAddedText(actorLabel: string | null, addedLabels: string[]): string {
  const added = addedLabels.length > 1
    ? `${addedLabels.slice(0, -1).join(", ")} and ${addedLabels[addedLabels.length - 1]}`
    : addedLabels[0] ?? "Someone";
  if (actorLabel) {
    return `${actorLabel} added ${added}`;
  }
  return `${added} ${addedLabels.length > 1 ? "were" : "was"} added`;
}

/** Same event, same document id, so a redelivered event can't post the line twice. */
export function eventMessageId(type: string, eventId: string): string {
  return `${type}_${eventId.replace(/[^A-Za-z0-9_-]/g, "_")}`;
}
