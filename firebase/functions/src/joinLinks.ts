/**
 * Pure logic for group join links (shared as a link or QR code). A group has at most one link,
 * and any member can turn it on or off. The link never adds anyone: whoever opens it can ask
 * to join, and they become a member when someone in the group approves. No phone number is
 * read, stored or returned. index.ts wires this to the Admin SDK.
 */
import {randomBytes} from "node:crypto";
import {HttpsError} from "firebase-functions/https";
import {groupFull, MAX_GROUP_MEMBERS, memberIdsOf, parseChatId, trimmed, type GroupTransaction} from "./groupInvites";
import {isValidDocId, requestObject, requireAuthUid, type CallableRequestLike} from "./members";

/** Keeps a link that got around from filling a group's info screen. */
export const MAX_OPEN_REQUESTS = 20;

/** 128 random bits in base64url. */
const CODE_PATTERN = /^[A-Za-z0-9_-]{22}$/;

type Data = Record<string, unknown>;

export interface JoinLinkTransaction extends Pick<
  GroupTransaction,
  "getChat" | "getUser" | "getInvite" | "listInvitedUids" | "updateMembers" | "recordAdder"
  | "deleteInvite" | "deleteJoinRequest"
> {
  /** The code of the group's link, when it is on. */
  getJoinCode(chatId: string): Promise<string | undefined>;
  /** The group a code belongs to. */
  getJoinCodeChatId(code: string): Promise<string | undefined>;
  createJoinLink(chatId: string, code: string): void;
  deleteJoinLink(chatId: string, code: string): void;
  /** Uids of the people waiting for an answer. */
  listJoinRequestUids(chatId: string): Promise<string[]>;
  createJoinRequest(chatId: string, uid: string): void;
}

export interface JoinLinkDeps {
  runTransaction<T>(fn: (tx: JoinLinkTransaction) => Promise<T>): Promise<T>;
  /** Counts one call for `uid`; false when over the limit. */
  consumeInviteQuota(uid: string): Promise<boolean>;
}

/**
 * Where the caller stands with the group behind a link: they can ask, are waiting for an
 * answer, have an invite they can accept, or are in it.
 */
export type JoinStatus = "open" | "requested" | "invited" | "member";

export interface JoinLinkInfo {
  status: JoinStatus;
  title?: string;
  /** Only for members. */
  chatId?: string;
}

function parseCode(value: unknown): string {
  if (typeof value !== "string" || !CODE_PATTERN.test(value)) {
    throw linkGone();
  }
  return value;
}

function linkGone(): HttpsError {
  return new HttpsError("not-found", "This link doesn't work any more. Ask for a new one.");
}

async function requireQuota(uid: string, deps: JoinLinkDeps): Promise<void> {
  if (!(await deps.consumeInviteQuota(uid))) {
    throw new HttpsError("resource-exhausted", "Too many tries. Wait a minute and try again.");
  }
}

async function requireOwnGroup(tx: JoinLinkTransaction, chatId: string, callerUid: string): Promise<string[]> {
  const chat = await tx.getChat(chatId);
  const memberIds = memberIdsOf(chat);
  // A missing chat and someone else's look the same, as in inviteToGroup.
  if (!chat || !memberIds.includes(callerUid)) {
    throw new HttpsError("permission-denied", "You are not a member of this group.");
  }
  if (chat.isGroup !== true) {
    throw new HttpsError("failed-precondition", "Only group chats can have an invite link.");
  }
  return memberIds;
}

/** Turns the group's link on or off. Turning it on again later makes a new code. */
export async function handleSetJoinLink(
  request: CallableRequestLike,
  deps: JoinLinkDeps,
  newCode: () => string = () => randomBytes(16).toString("base64url"),
): Promise<{code: string | null}> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  const {enabled} = body;
  if (typeof enabled !== "boolean") {
    throw new HttpsError("invalid-argument", "Turn the link on or off.");
  }
  await requireQuota(callerUid, deps);
  return deps.runTransaction(async (tx) => {
    await requireOwnGroup(tx, chatId, callerUid);
    const current = await tx.getJoinCode(chatId);
    if (enabled) {
      const code = current ?? newCode();
      if (!current) {
        tx.createJoinLink(chatId, code);
      }
      return {code};
    }
    if (current) {
      tx.deleteJoinLink(chatId, current);
    }
    return {code: null};
  });
}

async function openLink(
  tx: JoinLinkTransaction,
  code: string,
  callerUid: string,
): Promise<{chatId: string; chat: Data; waiting: string[]; info: JoinLinkInfo}> {
  const chatId = await tx.getJoinCodeChatId(code);
  const chat = chatId ? await tx.getChat(chatId) : undefined;
  const memberIds = memberIdsOf(chat);
  if (!chatId || !chat || chat.isGroup !== true || memberIds.length === 0) {
    throw linkGone();
  }
  const title = trimmed(chat.title);
  const name = title ? {title} : {};
  if (memberIds.includes(callerUid)) {
    return {chatId, chat, waiting: [], info: {status: "member", chatId, ...name}};
  }
  const invite = await tx.getInvite(chatId, callerUid);
  const waiting = await tx.listJoinRequestUids(chatId);
  const status = invite ? "invited" : waiting.includes(callerUid) ? "requested" : "open";
  return {chatId, chat, waiting, info: {status, ...name}};
}

/** What the app shows before someone asks: the group's name and where they stand. */
export async function handleOpenJoinLink(request: CallableRequestLike, deps: JoinLinkDeps): Promise<JoinLinkInfo> {
  const callerUid = requireAuthUid(request);
  const code = parseCode(requestObject(request.data).code);
  await requireQuota(callerUid, deps);
  return deps.runTransaction(async (tx) => (await openLink(tx, code, callerUid)).info);
}

export async function handleRequestToJoin(
  request: CallableRequestLike,
  deps: JoinLinkDeps & {
    /** Tells the group about a new request. Must not throw: the request is already saved. */
    notifyMembers(chatId: string, chat: Data, requesterUid: string): Promise<void>;
  },
): Promise<JoinLinkInfo> {
  const callerUid = requireAuthUid(request);
  const code = parseCode(requestObject(request.data).code);
  await requireQuota(callerUid, deps);
  const {chatId, chat, info, isNew} = await deps.runTransaction(async (tx) => {
    const opened = await openLink(tx, code, callerUid);
    if (opened.info.status !== "open") {
      return {...opened, isNew: false};
    }
    if (!(await tx.getUser(callerUid))) {
      throw new HttpsError("failed-precondition", "Finish setting up your profile first.");
    }
    if (opened.waiting.length >= MAX_OPEN_REQUESTS) {
      throw new HttpsError("failed-precondition", "Too many people are waiting to join this group. Try again later.");
    }
    tx.createJoinRequest(opened.chatId, callerUid);
    return {...opened, info: {...opened.info, status: "requested" as const}, isNew: true};
  });
  if (isNew) {
    await deps.notifyMembers(chatId, chat, callerUid);
  }
  return info;
}

/** Any member can approve or decline, just as any member can invite. */
export async function handleAnswerJoinRequest(
  request: CallableRequestLike,
  deps: JoinLinkDeps,
): Promise<{joined: boolean}> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  const chatId = parseChatId(body.chatId);
  const {uid, accept} = body;
  if (!isValidDocId(uid, 128)) {
    throw new HttpsError("invalid-argument", "Missing or invalid person.");
  }
  if (typeof accept !== "boolean") {
    throw new HttpsError("invalid-argument", "Choose Approve or Decline.");
  }
  const outcome = await deps.runTransaction(async (tx) => {
    const memberIds = await requireOwnGroup(tx, chatId, callerUid);
    const isWaiting = (await tx.listJoinRequestUids(chatId)).includes(uid);
    if (!accept || memberIds.includes(uid)) {
      if (isWaiting) {
        tx.deleteJoinRequest(chatId, uid);
      }
      return memberIds.includes(uid) ? "joined" : "declined";
    }
    if (!isWaiting) {
      return "gone";
    }
    const invited = await tx.listInvitedUids(chatId);
    if (!(await tx.getUser(uid))) {
      // Deleted their account. Returned, not thrown, so the useless request is still deleted.
      tx.deleteJoinRequest(chatId, uid);
      return "gone";
    }
    if (memberIds.length + invited.filter((other) => other !== uid).length >= MAX_GROUP_MEMBERS) {
      throw groupFull();
    }
    tx.updateMembers(chatId, [...memberIds, uid]);
    tx.recordAdder(chatId, uid, callerUid);
    tx.deleteJoinRequest(chatId, uid);
    if (invited.includes(uid)) {
      tx.deleteInvite(chatId, uid);
    }
    return "joined";
  });
  if (outcome === "gone") {
    throw new HttpsError("not-found", "That request is no longer open.");
  }
  return {joined: outcome === "joined"};
}

/** "Pat asked to join" over the group's name. */
export function joinRequestCopy(title: unknown, requesterName: string): {title: string; body: string} {
  return {title: trimmed(title) ?? "Group chat", body: `${requesterName} asked to join. Open Info to answer.`};
}
