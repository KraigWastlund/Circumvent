/**
 * Pure logic for the group callables: create a group, invite people to one, and
 * accept or decline an invite. Nobody becomes a member without accepting, and no
 * phone number is read, stored or returned. Firestore access is injected so this
 * module can be unit tested without emulators; index.ts wires it to the Admin SDK.
 */
import {HttpsError} from "firebase-functions/https";
import {isValidDocId, requestObject, requireAuthUid, type CallableRequestLike} from "./members";

/** Members plus people with an open invite. The Firestore rules cap memberIds at the same number. */
export const MAX_GROUP_MEMBERS = 16;
/** Chat title limit in the Firestore rules. */
export const MAX_TITLE_LENGTH = 80;

type Data = Record<string, unknown>;

export interface GroupInvite {
  chatId: string;
  uid: string;
  invitedBy: string;
  inviterName?: string;
  title?: string;
}

export interface GroupTransaction {
  getChat(chatId: string): Promise<Data | undefined>;
  getUser(uid: string): Promise<Data | undefined>;
  getInvite(chatId: string, uid: string): Promise<Data | undefined>;
  /** The person's blockedBy document: who has blocked them. */
  getBlockedBy(uid: string): Promise<Data | undefined>;
  /** Uids with an open invite to the group. */
  listInvitedUids(chatId: string): Promise<string[]>;
  /** Creates the chat with `creatorUid` as its only member and returns its id. */
  createGroup(creatorUid: string, title: string): string;
  createInvite(invite: GroupInvite): void;
  deleteInvite(chatId: string, uid: string): void;
  /** Drops the person's request to join, if they made one with the group's link. */
  deleteJoinRequest(chatId: string, uid: string): void;
  /** Writes memberIds and a server updatedAt. */
  updateMembers(chatId: string, memberIds: string[]): void;
  /** Notes who invited the new member, for the "Kraig added Logan" thread line. */
  recordAdder(chatId: string, addedUid: string, actorId: string): void;
}

export interface GroupDeps {
  runTransaction<T>(fn: (tx: GroupTransaction) => Promise<T>): Promise<T>;
  /** Counts one create or invite call for `uid`; false when over the limit. */
  consumeInviteQuota(uid: string): Promise<boolean>;
}

export interface InviteResult {
  /** People who now have an open invite, including any who already had one. */
  invited: string[];
}

export function parseChatId(value: unknown): string {
  if (!isValidDocId(value, 1500)) {
    throw new HttpsError("invalid-argument", "Missing or invalid chat.");
  }
  return value;
}

function parseUids(value: unknown): string[] {
  if (!Array.isArray(value) || value.length === 0 || !value.every((uid) => isValidDocId(uid, 128))) {
    throw new HttpsError("invalid-argument", "Missing or invalid person.");
  }
  const uids = [...new Set(value as string[])];
  if (uids.length > MAX_GROUP_MEMBERS) {
    throw groupFull();
  }
  return uids;
}

function parseTitle(value: unknown): string {
  const title = typeof value === "string" ? value.trim() : "";
  if (title.length === 0 || [...title].length > MAX_TITLE_LENGTH) {
    throw new HttpsError("invalid-argument", `Enter a group name of up to ${MAX_TITLE_LENGTH} characters.`);
  }
  return title;
}

export function groupFull(): HttpsError {
  return new HttpsError("failed-precondition", `This group is full (${MAX_GROUP_MEMBERS} members).`);
}

export function memberIdsOf(chat: Data | undefined): string[] {
  return chat && Array.isArray(chat.memberIds)
    ? chat.memberIds.filter((id): id is string => typeof id === "string" && id.length > 0)
    : [];
}

export function trimmed(value: unknown): string | undefined {
  const text = typeof value === "string" ? value.trim() : "";
  return text.length > 0 ? text : undefined;
}

async function requireQuota(uid: string, deps: GroupDeps): Promise<void> {
  if (!(await deps.consumeInviteQuota(uid))) {
    throw new HttpsError("resource-exhausted", "Too many invites. Wait a minute and try again.");
  }
}

function inviteFor(chatId: string, uid: string, callerUid: string, caller: Data | undefined, title: unknown): GroupInvite {
  const inviterName = trimmed(caller?.displayName);
  const groupTitle = trimmed(title);
  return {
    chatId,
    uid,
    invitedBy: callerUid,
    ...(inviterName ? {inviterName} : {}),
    ...(groupTitle ? {title: groupTitle} : {}),
  };
}

/** Those of `uids` who have an account. Throws when none do. */
async function existingPeople(tx: GroupTransaction, uids: string[]): Promise<string[]> {
  const users = await Promise.all(uids.map((uid) => tx.getUser(uid)));
  const people = uids.filter((_, index) => users[index] !== undefined);
  if (people.length === 0) {
    throw new HttpsError("not-found", "That person is not on Yak Yak.");
  }
  return people;
}

/**
 * A blocked person can't invite whoever blocked them. The message is the same whoever it is
 * about and doesn't mention a block, so the caller isn't told they were blocked.
 */
async function requireNotBlocked(tx: GroupTransaction, callerUid: string, uids: string[]): Promise<void> {
  const blockers = (await tx.getBlockedBy(callerUid))?.uids;
  if (Array.isArray(blockers) && uids.some((uid) => blockers.includes(uid))) {
    throw new HttpsError("failed-precondition", uids.length === 1
      ? "That person can't be invited right now."
      : "Someone you chose can't be invited right now.");
  }
}

export async function handleCreateGroup(
  request: CallableRequestLike,
  deps: GroupDeps,
): Promise<{chatId: string} & InviteResult> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  const title = parseTitle(body.title);
  const uids = parseUids(body.uids).filter((uid) => uid !== callerUid);
  if (uids.length === 0) {
    throw new HttpsError("invalid-argument", "Choose someone other than yourself.");
  }
  if (uids.length + 1 > MAX_GROUP_MEMBERS) {
    throw groupFull();
  }
  await requireQuota(callerUid, deps);
  return deps.runTransaction(async (tx) => {
    const caller = await tx.getUser(callerUid);
    if (!caller) {
      throw new HttpsError("failed-precondition", "Finish setting up your profile first.");
    }
    const people = await existingPeople(tx, uids);
    await requireNotBlocked(tx, callerUid, people);
    const chatId = tx.createGroup(callerUid, title);
    people.forEach((uid) => tx.createInvite(inviteFor(chatId, uid, callerUid, caller, title)));
    return {chatId, invited: people};
  });
}

async function invite(callerUid: string, chatId: string, uids: string[], deps: GroupDeps): Promise<InviteResult> {
  await requireQuota(callerUid, deps);
  return deps.runTransaction(async (tx) => {
    // Transactions require all reads before writes.
    const chat = await tx.getChat(chatId);
    const memberIds = memberIdsOf(chat);
    // A missing chat and a chat the caller is not in look the same, so the
    // callable can't be used to probe which chat ids exist.
    if (!chat || !memberIds.includes(callerUid)) {
      throw new HttpsError("permission-denied", "You are not a member of this group.");
    }
    if (chat.isGroup !== true) {
      throw new HttpsError("failed-precondition", "People can only be invited to group chats.");
    }
    const candidates = uids.filter((uid) => !memberIds.includes(uid));
    if (candidates.length === 0) {
      throw new HttpsError("already-exists", "That person is already in this group.");
    }
    const open = await tx.listInvitedUids(chatId);
    const people = await existingPeople(tx, candidates);
    await requireNotBlocked(tx, callerUid, people);
    const caller = await tx.getUser(callerUid);
    const added = people.filter((uid) => !open.includes(uid));
    if (added.length > 0 && memberIds.length + open.length + added.length > MAX_GROUP_MEMBERS) {
      throw new HttpsError(
        "failed-precondition",
        `A group can have up to ${MAX_GROUP_MEMBERS} people, counting open invites.`,
      );
    }
    added.forEach((uid) => tx.createInvite(inviteFor(chatId, uid, callerUid, caller, chat.title)));
    return {invited: people};
  });
}

export async function handleInviteToGroup(request: CallableRequestLike, deps: GroupDeps): Promise<InviteResult> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  return invite(callerUid, parseChatId(body.chatId), parseUids(body.uids), deps);
}

/**
 * What app builds up to 15 call to add someone found by name. It used to add them
 * right away; now it sends an invite. Those builds need `added` in the response.
 */
export async function handleAddGroupMemberByUid(
  request: CallableRequestLike,
  deps: GroupDeps,
): Promise<{added: false; invited: true; uid: string}> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  const [uid] = parseUids([body.uid]);
  await invite(callerUid, chatId, [uid], deps);
  return {added: false, invited: true, uid};
}

export async function handleRespondToGroupInvite(
  request: CallableRequestLike,
  deps: GroupDeps,
): Promise<{joined: boolean}> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  const {accept} = body;
  if (typeof accept !== "boolean") {
    throw new HttpsError("invalid-argument", "Choose Join or Decline.");
  }
  const outcome = await deps.runTransaction(async (tx) => {
    const openInvite = await tx.getInvite(chatId, callerUid);
    if (!accept) {
      if (openInvite) {
        tx.deleteInvite(chatId, callerUid);
      }
      return "declined";
    }
    const chat = await tx.getChat(chatId);
    const memberIds = memberIdsOf(chat);
    if (memberIds.includes(callerUid)) {
      if (openInvite) {
        tx.deleteInvite(chatId, callerUid);
      }
      return "joined";
    }
    if (!openInvite) {
      return "gone";
    }
    if (!chat || chat.isGroup !== true || memberIds.length === 0) {
      // Everyone left. Returned, not thrown, so the useless invite is still deleted.
      tx.deleteInvite(chatId, callerUid);
      return "gone";
    }
    if (memberIds.length >= MAX_GROUP_MEMBERS) {
      throw groupFull();
    }
    if (!(await tx.getUser(callerUid))) {
      throw new HttpsError("failed-precondition", "Finish setting up your profile first.");
    }
    tx.updateMembers(chatId, [...memberIds, callerUid]);
    if (typeof openInvite.invitedBy === "string") {
      tx.recordAdder(chatId, callerUid, openInvite.invitedBy);
    }
    tx.deleteInvite(chatId, callerUid);
    tx.deleteJoinRequest(chatId, callerUid);
    return "joined";
  });
  if (outcome === "gone") {
    throw new HttpsError("not-found", "That invite is no longer available.");
  }
  return {joined: outcome === "joined"};
}
