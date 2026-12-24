/**
 * Pure logic for blocking and reporting people. Firestore access is injected, as in
 * members.ts; index.ts wires it to the Admin SDK.
 */
import {HttpsError} from "firebase-functions/https";
import {isValidDocId, requestObject, requireAuthUid, type CallableRequestLike} from "./members";
import {isSystemMessageType} from "./systemMessages";

type Data = Record<string, unknown>;

export const MAX_BLOCKED_PEOPLE = 500;
export const REPORT_RATE_LIMIT = 10;
export const REPORT_RATE_WINDOW_MS = 60 * 60_000;
export const MAX_REPORT_NOTE_LENGTH = 1000;

/** Wire values of the reasons in the app's report screen. */
export const REPORT_REASONS = {
  harassment: "Harassment or bullying",
  sexual: "Sexual content",
  violence: "Violence or threats",
  spam: "Spam or scam",
  other: "Something else",
} as const;

export type ReportReason = keyof typeof REPORT_REASONS;

function uidList(value: unknown): string[] {
  return Array.isArray(value)
    ? value.filter((uid): uid is string => typeof uid === "string" && uid.length > 0)
    : [];
}

function parseTargetUid(uid: unknown, callerUid: string): string {
  if (!isValidDocId(uid, 128)) {
    throw new HttpsError("invalid-argument", "Missing or invalid person.");
  }
  if (uid === callerUid) {
    throw new HttpsError("invalid-argument", "Choose someone other than yourself.");
  }
  return uid;
}

// ---------------------------------------------------------------
// setUserBlocked
// ---------------------------------------------------------------

/** blocks/{uid}: who uid blocked. blockedBy/{uid}: who blocked uid. */
export type BlockCollection = "blocks" | "blockedBy";

export interface BlockTransaction {
  userExists(uid: string): Promise<boolean>;
  getList(collection: BlockCollection, uid: string): Promise<Data | undefined>;
  setList(collection: BlockCollection, uid: string, uids: string[]): void;
}

export interface BlockDeps {
  runTransaction<T>(fn: (tx: BlockTransaction) => Promise<T>): Promise<T>;
}

export async function handleSetUserBlocked(
  request: CallableRequestLike,
  deps: BlockDeps,
): Promise<{uid: string; blocked: boolean}> {
  const callerUid = requireAuthUid(request);
  const body = requestObject(request.data);
  const targetUid = parseTargetUid(body.uid, callerUid);
  const blocked = body.blocked;
  if (typeof blocked !== "boolean") {
    throw new HttpsError("invalid-argument", "Choose whether to block or unblock.");
  }

  await deps.runTransaction(async (tx) => {
    const mine = uidList((await tx.getList("blocks", callerUid))?.uids);
    const theirs = uidList((await tx.getList("blockedBy", targetUid))?.uids);
    if (blocked && !mine.includes(targetUid)) {
      if (!(await tx.userExists(targetUid))) {
        throw new HttpsError("not-found", "That person is not on Yak Yak.");
      }
      if (mine.length >= MAX_BLOCKED_PEOPLE) {
        throw new HttpsError("failed-precondition", `You can block up to ${MAX_BLOCKED_PEOPLE} people.`);
      }
    }
    const change = (uids: string[], uid: string) => {
      const others = uids.filter((existing) => existing !== uid);
      return blocked ? [...others, uid] : others;
    };
    tx.setList("blocks", callerUid, change(mine, targetUid));
    tx.setList("blockedBy", targetUid, change(theirs, callerUid));
  });
  return {uid: targetUid, blocked};
}

// ---------------------------------------------------------------
// reportUser
// ---------------------------------------------------------------

export interface ReportRequest {
  chatId: string;
  uid: string;
  messageId: string | null;
  reason: ReportReason;
  note: string;
}

export interface ReportedPerson {
  uid: string;
  displayName: string | null;
  phoneNumber: string | null;
}

export interface ReportDocument {
  status: "open";
  reason: ReportReason;
  note: string;
  reporter: ReportedPerson;
  reported: ReportedPerson;
  chat: {id: string; isGroup: boolean; title: string | null; memberIds: string[]};
  /** What the message said when it was reported; null when a person was reported. */
  message: Data | null;
}

export interface ReportDeps {
  /** Atomically records one report for `uid`; false when over the limit. */
  consumeReportQuota(uid: string): Promise<boolean>;
  getChat(chatId: string): Promise<Data | undefined>;
  getMessage(chatId: string, messageId: string): Promise<Data | undefined>;
  getUser(uid: string): Promise<Data | undefined>;
  /** Saves the report and returns its id. */
  saveReport(report: ReportDocument): Promise<string>;
}

export function parseReportRequest(data: unknown, callerUid: string): ReportRequest {
  const body = requestObject(data);
  if (!isValidDocId(body.chatId, 1500)) {
    throw new HttpsError("invalid-argument", "Missing or invalid chat.");
  }
  const uid = parseTargetUid(body.uid, callerUid);
  const messageId = body.messageId ?? null;
  if (messageId !== null && !isValidDocId(messageId, 1500)) {
    throw new HttpsError("invalid-argument", "Missing or invalid message.");
  }
  if (typeof body.reason !== "string" || !Object.hasOwn(REPORT_REASONS, body.reason)) {
    throw new HttpsError("invalid-argument", "Choose a reason.");
  }
  const note = body.note ?? "";
  if (typeof note !== "string" || note.length > MAX_REPORT_NOTE_LENGTH) {
    throw new HttpsError("invalid-argument", `Keep the details under ${MAX_REPORT_NOTE_LENGTH} characters.`);
  }
  return {chatId: body.chatId, uid, messageId, reason: body.reason as ReportReason, note: note.trim()};
}

function textOrNull(value: unknown): string | null {
  return typeof value === "string" && value.trim().length > 0 ? value.trim() : null;
}

const REPORTED_MESSAGE_FIELDS = [
  "senderId", "type", "text", "gif", "mediaPath", "thumbnailPath", "createdAt", "editedAt", "deleted",
];

export async function handleReportUser(
  request: CallableRequestLike,
  deps: ReportDeps,
): Promise<{reportId: string}> {
  const callerUid = requireAuthUid(request);
  const {chatId, uid, messageId, reason, note} = parseReportRequest(request.data, callerUid);

  // As in addGroupMemberByUid, a missing chat looks the same as one the caller isn't in.
  const chat = await deps.getChat(chatId);
  const memberIds = uidList(chat?.memberIds);
  if (!chat || !memberIds.includes(callerUid)) {
    throw new HttpsError("permission-denied", "You are not a member of this chat.");
  }

  let message: Data | null = null;
  if (messageId === null) {
    if (!memberIds.includes(uid)) {
      throw new HttpsError("not-found", "That person is no longer in this chat.");
    }
  } else {
    // The sender may have left the group since; their message can still be reported.
    const found = await deps.getMessage(chatId, messageId);
    if (!found || isSystemMessageType(found.type) || found.senderId !== uid) {
      throw new HttpsError("not-found", "That message is no longer available.");
    }
    message = {id: messageId};
    for (const field of REPORTED_MESSAGE_FIELDS) {
      if (found[field] !== undefined) {
        message[field] = found[field];
      }
    }
  }

  if (!(await deps.consumeReportQuota(callerUid))) {
    throw new HttpsError("resource-exhausted", "You've sent a lot of reports. Try again in an hour.");
  }

  const [reporter, reported] = await Promise.all([callerUid, uid].map(async (personUid) => {
    const user = await deps.getUser(personUid);
    return {
      uid: personUid,
      displayName: textOrNull(user?.displayName),
      phoneNumber: textOrNull(user?.phoneNumber),
    };
  }));
  const reportId = await deps.saveReport({
    status: "open",
    reason,
    note,
    reporter,
    reported,
    chat: {id: chatId, isGroup: chat.isGroup === true, title: textOrNull(chat.title), memberIds},
    message,
  });
  return {reportId};
}

/** Storage objects of the reported message, only inside its sender's folder of that chat. */
export function reportMediaPaths(report: ReportDocument): string[] {
  const prefix = `chats/${report.chat.id}/media/${report.reported.uid}/`;
  const paths = [report.message?.mediaPath, report.message?.thumbnailPath]
    .filter((path): path is string => typeof path === "string"
      && path.startsWith(prefix)
      && !path.slice(prefix.length).includes("/"));
  return [...new Set(paths)];
}

export function reportNotifyUids(config: Data | undefined): string[] {
  return [...new Set(uidList(config?.notifyUids))].filter((uid) => isValidDocId(uid, 128));
}

/** Lock-screen text, so it leaves out the message and the note. */
export function reportNotification(report: ReportDocument): {title: string; body: string} {
  const reporter = report.reporter.displayName ?? "Someone";
  const reported = report.reported.displayName ?? "someone";
  const what = report.message ? `a message from ${reported}` : reported;
  return {title: "New Yak Yak report", body: `${reporter} reported ${what}: ${REPORT_REASONS[report.reason]}`};
}
