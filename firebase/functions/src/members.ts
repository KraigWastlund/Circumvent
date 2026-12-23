/**
 * Pure logic for the member directory callable (search by name), plus request
 * validation shared with groupInvites.ts. Firestore access is injected so this module can be unit
 * tested without emulators; index.ts wires it to the Admin SDK.
 */
import {HttpsError} from "firebase-functions/https";

export const SEARCH_MIN_QUERY_LENGTH = 2;
/** Display names are capped at 40 characters by the Firestore rules. */
export const SEARCH_MAX_QUERY_LENGTH = 40;
export const SEARCH_MAX_RESULTS = 10;
export const SEARCH_RATE_LIMIT = 30;
export const SEARCH_RATE_WINDOW_MS = 60_000;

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
