/** Message type of the "Kraig added Logan" thread line. Only the server can write it. */
export const MEMBER_ADDED_TYPE = "memberAdded";

/**
 * senderId of server-written messages. Deliberately not a real uid: the rules let a
 * message's sender delete it, and nobody may delete a system message.
 */
export const SYSTEM_SENDER_ID = "system";

export interface MembershipSnapshot {
  memberIds?: unknown;
  memberPhones?: unknown;
  isGroup?: unknown;
}

export interface MemberAddition {
  addedIds: string[];
  /** Who added them, or null when that can't be established. */
  actorId: string | null;
}

export function isSystemMessageType(type: unknown): boolean {
  return type === MEMBER_ADDED_TYPE;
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
 * Who added someone through addGroupMemberByUid. That write is made by the server, so
 * Firestore reports a service account rather than the person who asked for it.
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

/** Display name, else phone number, else "Someone". Always a single line. */
export function memberLabel(displayName: unknown, phone: unknown): string {
  for (const value of [displayName, phone]) {
    if (typeof value === "string") {
      const label = value.replace(/\s+/g, " ").trim();
      if (label.length > 0) {
        return label;
      }
    }
  }
  return "Someone";
}

export function phoneFor(chat: MembershipSnapshot, uid: string): unknown {
  const phones = chat.memberPhones;
  return phones && typeof phones === "object" ? (phones as Record<string, unknown>)[uid] : undefined;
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
export function memberAddedMessageId(eventId: string): string {
  return `${MEMBER_ADDED_TYPE}_${eventId.replace(/[^A-Za-z0-9_-]/g, "_")}`;
}
