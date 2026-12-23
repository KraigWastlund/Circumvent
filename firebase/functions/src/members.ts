/**
 * Pure logic for the member directory callables (search by name, add a group
 * member by uid). Firestore access is injected so this module can be unit
 * tested without emulators; index.ts wires it to the Admin SDK.
 */
import {HttpsError} from "firebase-functions/https";

export const SEARCH_MIN_QUERY_LENGTH = 2;
/** Display names are capped at 40 characters by the Firestore rules. */
export const SEARCH_MAX_QUERY_LENGTH = 40;
export const SEARCH_MAX_RESULTS = 10;
export const SEARCH_RATE_LIMIT = 30;
export const SEARCH_RATE_WINDOW_MS = 60_000;
export const MAX_GROUP_MEMBERS = 16;

const E164_PATTERN = /^\+[1-9][0-9]{6,14}$/;
const AVATAR_COLOR_PATTERN = /^#[0-9A-Fa-f]{6}$/;

/** The only fields a search result may ever carry. */
export interface DirectoryResult {
  uid: string;
  displayName: string;
  avatarColor: string;
  photoURL?: string;
}

export interface ProfileRecord {
  /** Document id (the uid). */
  id: string;
  data: Record<string, unknown> | undefined;
}

export interface CallableRequestLike {
  auth?: {uid?: unknown} | null;
  data?: unknown;
}

export interface RateLimitState {
  windowStartMs: number;
  count: number;
}

export interface RateLimitDecision {
  allowed: boolean;
  next: RateLimitState;
}

// ---------------------------------------------------------------
// Shared validation
// ---------------------------------------------------------------

export function requireAuthUid(request: CallableRequestLike): string {
  const uid = request.auth?.uid;
  if (typeof uid !== "string" || uid.length === 0) {
    throw new HttpsError("unauthenticated", "Sign in to continue.");
  }
  return uid;
}

export function requestObject(data: unknown): Record<string, unknown> {
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    throw new HttpsError("invalid-argument", "Missing request data.");
  }
  return data as Record<string, unknown>;
}

export function isValidDocId(value: unknown, maxLength: number): value is string {
  return typeof value === "string"
    && value.length >= 1
    && value.length <= maxLength
    && !value.includes("/")
    && value !== "."
    && value !== "..";
}

// ---------------------------------------------------------------
// searchUsersByName
// ---------------------------------------------------------------

/** Lowercases, strips diacritics and collapses whitespace for matching. */
export function foldForSearch(value: string): string {
  return value
    .normalize("NFD")
    .replace(/\p{M}+/gu, "")
    .toLowerCase()
    .replace(/\s+/g, " ")
    .trim();
}

export function parseSearchQuery(data: unknown): string {
  const raw = requestObject(data).query;
  if (typeof raw !== "string") {
    throw new HttpsError("invalid-argument", "Enter a name to search for.");
  }
  const query = raw.trim();
  if ([...query].length < SEARCH_MIN_QUERY_LENGTH) {
    throw new HttpsError(
      "invalid-argument",
      `Type at least ${SEARCH_MIN_QUERY_LENGTH} letters to search.`,
    );
  }
  if ([...query].length > SEARCH_MAX_QUERY_LENGTH) {
    throw new HttpsError(
      "invalid-argument",
      `Search for at most ${SEARCH_MAX_QUERY_LENGTH} characters.`,
    );
  }
  return query;
}

/**
 * True when the folded query is a prefix of the whole folded name, or of any
 * word in it ("smi" matches "John Smith").
 */
export function nameMatches(displayName: string, foldedQuery: string): boolean {
  const name = foldForSearch(displayName);
  if (foldedQuery.length === 0) {
    return false;
  }
  if (name.startsWith(foldedQuery)) {
    return true;
  }
  return name.split(" ").some((word) => word.startsWith(foldedQuery));
}

/** Copies only whitelisted, well-formed fields. Never anything else. */
export function toDirectoryResult(record: ProfileRecord): DirectoryResult | null {
  const data = record.data;
  if (!data || !isValidDocId(record.id, 128)) {
    return null;
  }
  const displayName = typeof data.displayName === "string" ? data.displayName.trim() : "";
  if (displayName.length === 0) {
    return null;
  }
  const avatarColor = typeof data.avatarColor === "string"
    && AVATAR_COLOR_PATTERN.test(data.avatarColor)
    ? data.avatarColor
    : "#8E8E93";
  const result: DirectoryResult = {uid: record.id, displayName, avatarColor};
  if (typeof data.photoURL === "string" && data.photoURL.startsWith("https://")) {
    result.photoURL = data.photoURL;
  }
  return result;
}

export function compareResults(a: DirectoryResult, b: DirectoryResult): number {
  const nameA = foldForSearch(a.displayName);
  const nameB = foldForSearch(b.displayName);
  if (nameA !== nameB) {
    return nameA < nameB ? -1 : 1;
  }
  if (a.displayName !== b.displayName) {
    return a.displayName < b.displayName ? -1 : 1;
  }
  return a.uid < b.uid ? -1 : (a.uid > b.uid ? 1 : 0);
}

export function searchProfiles(
  profiles: Iterable<ProfileRecord>,
  query: string,
  callerUid: string,
  limit = SEARCH_MAX_RESULTS,
): DirectoryResult[] {
  const folded = foldForSearch(query);
  const matches: DirectoryResult[] = [];
  for (const record of profiles) {
    if (record.id === callerUid) {
      continue;
    }
    const result = toDirectoryResult(record);
    if (result && nameMatches(result.displayName, folded)) {
      matches.push(result);
    }
  }
  matches.sort(compareResults);
  return matches.slice(0, Math.max(0, limit));
}

/** Fixed-window counter: at most `limit` calls per `windowMs`. */
export function applyRateLimit(
  state: unknown,
  nowMs: number,
  limit = SEARCH_RATE_LIMIT,
  windowMs = SEARCH_RATE_WINDOW_MS,
): RateLimitDecision {
  const previous = parseRateLimitState(state);
  const windowOpen = previous !== null
    && nowMs >= previous.windowStartMs
    && nowMs - previous.windowStartMs < windowMs;
  if (!windowOpen) {
    return {allowed: true, next: {windowStartMs: nowMs, count: 1}};
  }
  if (previous.count >= limit) {
    return {allowed: false, next: previous};
  }
  return {
    allowed: true,
    next: {windowStartMs: previous.windowStartMs, count: previous.count + 1},
  };
}

export function parseRateLimitState(state: unknown): RateLimitState | null {
  if (!state || typeof state !== "object") {
    return null;
  }
  const {windowStartMs, count} = state as Record<string, unknown>;
  if (typeof windowStartMs !== "number" || !Number.isFinite(windowStartMs)
    || typeof count !== "number" || !Number.isFinite(count)) {
    return null;
  }
  return {windowStartMs, count};
}

export interface SearchDeps {
  /** Atomically records one search for `uid`; false when over the limit. */
  consumeSearchQuota(uid: string): Promise<boolean>;
  listProfiles(): Promise<ProfileRecord[]>;
}

export async function handleSearchUsersByName(
  request: CallableRequestLike,
  deps: SearchDeps,
): Promise<{results: DirectoryResult[]}> {
  const callerUid = requireAuthUid(request);
  const query = parseSearchQuery(request.data);
  if (!(await deps.consumeSearchQuota(callerUid))) {
    throw new HttpsError(
      "resource-exhausted",
      "Too many searches. Wait a minute and try again.",
    );
  }
  const profiles = await deps.listProfiles();
  return {results: searchProfiles(profiles, query, callerUid)};
}

// ---------------------------------------------------------------
// addGroupMemberByUid
// ---------------------------------------------------------------

export interface AddMemberRequest {
  chatId: string;
  uid: string;
}

export interface AddMemberPlan {
  memberIds: string[];
  memberPhones: Record<string, string>;
}

export function parseAddMemberRequest(data: unknown): AddMemberRequest {
  const body = requestObject(data);
  if (!isValidDocId(body.chatId, 1500)) {
    throw new HttpsError("invalid-argument", "Missing or invalid chat.");
  }
  if (!isValidDocId(body.uid, 128)) {
    throw new HttpsError("invalid-argument", "Missing or invalid person.");
  }
  return {chatId: body.chatId, uid: body.uid};
}

/**
 * Validates the add and returns the new memberIds / memberPhones. memberPhones
 * keeps the existing entries of current members and gains the target's phone,
 * so its keys always equal memberIds.
 */
export function planAddMember(input: {
  callerUid: string;
  targetUid: string;
  chat: Record<string, unknown> | undefined;
  targetUser: Record<string, unknown> | undefined;
  /** The caller's blockedBy document: who has blocked them. */
  callerBlockedBy?: Record<string, unknown>;
}): AddMemberPlan {
  const {callerUid, targetUid, chat, targetUser, callerBlockedBy} = input;
  // A missing chat and a chat the caller is not in look the same, so the
  // callable can't be used to probe which chat ids exist.
  const memberIds = chat && Array.isArray(chat.memberIds)
    ? chat.memberIds.filter((id): id is string => typeof id === "string" && id.length > 0)
    : [];
  if (!chat || !memberIds.includes(callerUid)) {
    throw new HttpsError("permission-denied", "You are not a member of this group.");
  }
  if (chat.isGroup !== true) {
    throw new HttpsError("failed-precondition", "Members can only be added to group chats.");
  }
  if (memberIds.includes(targetUid)) {
    throw new HttpsError("already-exists", "That person is already in this group.");
  }
  if (memberIds.length >= MAX_GROUP_MEMBERS) {
    throw new HttpsError(
      "failed-precondition",
      `This group is full (${MAX_GROUP_MEMBERS} members).`,
    );
  }
  if (!targetUser) {
    throw new HttpsError("not-found", "That person is not on Yak Yak.");
  }
  const phone = targetUser.phoneNumber;
  // Being blocked gets the same answer as any other person who can't be added, so the
  // caller isn't told about the block.
  const isBlocked = Array.isArray(callerBlockedBy?.uids) && callerBlockedBy.uids.includes(targetUid);
  if (isBlocked || typeof phone !== "string" || !E164_PATTERN.test(phone)) {
    throw new HttpsError("failed-precondition", "That person can't be added right now.");
  }

  const existingPhones = chat.memberPhones && typeof chat.memberPhones === "object"
    && !Array.isArray(chat.memberPhones)
    ? chat.memberPhones as Record<string, unknown>
    : {};
  const memberPhones: Record<string, string> = {};
  for (const memberId of memberIds) {
    const existing = existingPhones[memberId];
    if (typeof existing === "string") {
      memberPhones[memberId] = existing;
    }
  }
  memberPhones[targetUid] = phone;
  return {memberIds: [...memberIds, targetUid], memberPhones};
}

export interface AddMemberTransaction {
  getChat(chatId: string): Promise<Record<string, unknown> | undefined>;
  getUser(uid: string): Promise<Record<string, unknown> | undefined>;
  getBlockedBy(uid: string): Promise<Record<string, unknown> | undefined>;
  /** Writes memberIds, memberPhones and a server updatedAt. */
  updateChatMembers(chatId: string, plan: AddMemberPlan): void;
  /** Notes who made this add, for the "Kraig added Logan" thread line. */
  recordAdder(chatId: string, addedUid: string, actorId: string): void;
}

export interface AddMemberDeps {
  runTransaction<T>(fn: (tx: AddMemberTransaction) => Promise<T>): Promise<T>;
}

export async function handleAddGroupMemberByUid(
  request: CallableRequestLike,
  deps: AddMemberDeps,
): Promise<{added: true; uid: string}> {
  const callerUid = requireAuthUid(request);
  const {chatId, uid} = parseAddMemberRequest(request.data);
  await deps.runTransaction(async (tx) => {
    // Transactions require all reads before writes.
    const chat = await tx.getChat(chatId);
    const targetUser = await tx.getUser(uid);
    const callerBlockedBy = await tx.getBlockedBy(callerUid);
    const plan = planAddMember({callerUid, targetUid: uid, chat, targetUser, callerBlockedBy});
    tx.updateChatMembers(chatId, plan);
    tx.recordAdder(chatId, uid, callerUid);
  });
  return {added: true, uid};
}
