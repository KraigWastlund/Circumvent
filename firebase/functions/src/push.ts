import {SYSTEM_SOUND} from "./alertSounds";
import {GEM_BLITZ_KIND, GEM_BLITZ_NAME} from "./gemBlitz";
import {LINKS_KIND, LINKS_NAME} from "./links";
import {SPRINT_KIND, SPRINT_NAME} from "./sprint2048";
import {QUICK_DRAW_KIND, QUICK_DRAW_NAME} from "./quickDraw";
import {SUDOKU_KIND, SUDOKU_NAME} from "./sudokuMini";
import {WORD_BOMB_KIND, WORD_BOMB_NAME} from "./wordBomb";
import {WORD_GUESS_KIND, WORD_GUESS_NAME} from "./wordGuess";
import {WORD_HUNT_KIND, WORD_HUNT_NAME} from "./wordHunt";

export type MessageType = "text" | "image" | "video" | "audio";

/** "thumbsUp", "heart", "laugh", or any single emoji. */
export type Tapback = string;

export interface ChatMessagePayload {
  senderId?: unknown;
  type?: unknown;
  text?: unknown;
  /** GIF messages are text messages ("GIF") that carry this map. */
  gif?: unknown;
  /** Polls are text messages that carry this map; their text lists every choice. */
  poll?: unknown;
  /** Game cards are text messages that carry this map; their text is for older app versions. */
  game?: unknown;
  /** Mentioned members: uid -> the name as written in the text, maybe after an @. */
  mentions?: unknown;
}

export interface ChatPayload {
  memberIds?: unknown;
  title?: unknown;
  isGroup?: unknown;
  mutedBy?: unknown;
  memberDisplayNames?: unknown;
}

export interface DeviceToken {
  uid: string;
  deviceId: string;
  token: string;
}

export interface PushMessage {
  token: string;
  notification: {title: string; body: string};
  data: {
    chatId: string;
    messageId: string;
    senderId: string;
    type: string;
    /** "true" for one-to-one messages: the iOS app shows those with the sender's picture. */
    directMessage?: string;
    senderPhotoURL?: string;
    senderColor?: string;
  };
  android: {
    priority: "high";
    notification: {channelId: string; sound: string; tag: string};
  };
  apns: {
    payload: {
      aps: {
        alert: {title: string; body: string};
        sound: string;
        category: string;
        /** Left out when the count is unknown, which leaves the icon's badge as it is. */
        badge?: number;
        /** Wakes the iOS app for a moment, so it can pass the badge on to an Apple Watch. */
        contentAvailable?: boolean;
        /** Lets the iOS notification extension add the sender's picture. */
        mutableContent?: boolean;
        /** Stacks a chat's notifications together. */
        threadId?: string;
      };
    };
  };
}

const TAPBACK_EMOJI: Record<string, string> = {
  thumbsUp: "👍",
  heart: "❤️",
  laugh: "😂",
};

/** Exactly one emoji. Keep the same as isValidTapbackValue in firestore.rules. */
const SINGLE_EMOJI =
  /^([0-9#*]\u{FE0F}?\u{20E3}|[\u{1F1E6}-\u{1F1FF}]{2}|[\u{A9}\u{AE}\u{203C}-\u{2BFF}\u{3030}\u{303D}\u{3297}\u{3299}\u{1F000}-\u{1F1E5}\u{1F200}-\u{1FAFF}][\u{FE0F}\u{1F3FB}-\u{1F3FF}]{0,2}[\u{E0020}-\u{E007F}]*(\u{200D}[\u{A9}\u{AE}\u{203C}-\u{2BFF}\u{3030}\u{303D}\u{3297}\u{3299}\u{1F000}-\u{1F1E5}\u{1F200}-\u{1FAFF}][\u{FE0F}\u{1F3FB}-\u{1F3FF}]{0,2}[\u{E0020}-\u{E007F}]*)*)$/u;

/** Gives the notification its Reply action. Same as NotificationRouting.messageCategory in the iOS app. */
const MESSAGE_CATEGORY = "message";

const STALE_TOKEN_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
]);

export function isMessageType(value: unknown): value is MessageType {
  return value === "text" || value === "image" || value === "video" || value === "audio";
}

export function isTapback(value: unknown): value is Tapback {
  return typeof value === "string" &&
    (Object.hasOwn(TAPBACK_EMOJI, value) || (value.length <= 32 && SINGLE_EMOJI.test(value)));
}

export function tapbackEmoji(tapback: Tapback): string {
  return Object.hasOwn(TAPBACK_EMOJI, tapback) ? TAPBACK_EMOJI[tapback] : tapback;
}

export function recipientIds(memberIds: unknown, senderId: unknown): string[] {
  if (!Array.isArray(memberIds) || typeof senderId !== "string" || senderId.length === 0) {
    return [];
  }

  const unique = new Set<string>();
  for (const memberId of memberIds) {
    if (typeof memberId === "string" && memberId.length > 0 && memberId !== senderId) {
      unique.add(memberId);
    }
  }
  return [...unique];
}

export function mutedUids(mutedBy: unknown): Set<string> {
  const muted = new Set<string>();
  if (!mutedBy || typeof mutedBy !== "object" || Array.isArray(mutedBy)) {
    return muted;
  }
  for (const [uid, value] of Object.entries(mutedBy as Record<string, unknown>)) {
    if (uid.length > 0 && value === true) {
      muted.add(uid);
    }
  }
  return muted;
}

export function unmutedRecipientIds(
  memberIds: unknown,
  senderId: unknown,
  mutedBy: unknown,
): string[] {
  const muted = mutedUids(mutedBy);
  return recipientIds(memberIds, senderId).filter((uid) => !muted.has(uid));
}

function shortened(text: string): string {
  return text.length > 120 ? `${text.slice(0, 117)}...` : text;
}

function pollQuestion(poll: unknown): string | null {
  const question = poll !== null && typeof poll === "object" ? (poll as {question?: unknown}).question : null;
  return typeof question === "string" && question.trim().length > 0 ? question.trim() : null;
}

/** Whether `name` stands in the text after an @ or as whole words. */
function isWritten(name: string, text: string): boolean {
  if (text.includes(`@${name}`)) {
    return true;
  }
  const escaped = name.replace(/[\\^$.*+?()[\]{}|/]/g, "\\$&");
  return new RegExp(`(?<![\\p{L}\\p{N}])${escaped}(?![\\p{L}\\p{N}])`, "u").test(text);
}

/**
 * People mentioned in the message. The sender's app writes the list, so a person only counts
 * when their name really is in the text: a mention can't be hidden.
 */
export function mentionedUids(message: ChatMessagePayload): Set<string> {
  const mentioned = new Set<string>();
  const {type, text, mentions} = message;
  if (type !== "text" || typeof text !== "string" ||
    !mentions || typeof mentions !== "object" || Array.isArray(mentions)) {
    return mentioned;
  }
  for (const [uid, name] of Object.entries(mentions as Record<string, unknown>)) {
    if (uid.length > 0 && typeof name === "string" && name.trim().length > 0 && isWritten(name, text)) {
      mentioned.add(uid);
    }
  }
  return mentioned;
}

/**
 * Members who muted the chat but are mentioned in the message, so they are notified anyway.
 * `blockedSenderUids` (who has blocked the sender) keeps a blocked person from getting
 * through a mute.
 */
export function mentionedMutedIds(
  chat: ChatPayload,
  message: ChatMessagePayload,
  blockedSenderUids: string[] = [],
): string[] {
  const muted = mutedUids(chat.mutedBy);
  const mentioned = mentionedUids(message);
  return recipientIds(chat.memberIds, message.senderId)
    .filter((uid) => muted.has(uid) && mentioned.has(uid) && !blockedSenderUids.includes(uid));
}

export function notificationBody(message: ChatMessagePayload): string {
  const type = isMessageType(message.type) ? message.type : "text";
  if (type === "image") {
    return "Sent a photo";
  }
  if (type === "video") {
    return "Sent a video";
  }
  if (type === "audio") {
    return "Sent a voice message";
  }
  if (type === "text" && message.gif !== null && typeof message.gif === "object") {
    return "Sent a GIF";
  }
  if (type === "text" && message.game !== null && typeof message.game === "object") {
    const {kind, level} = message.game as {kind: string; level: string};
    if (kind === WORD_GUESS_KIND) {
      return `Started a game of ${WORD_GUESS_NAME}`;
    }
    if (kind === GEM_BLITZ_KIND) {
      return `Started a game of ${GEM_BLITZ_NAME}`;
    }
    if (kind === WORD_HUNT_KIND) {
      return `Started a game of ${WORD_HUNT_NAME}`;
    }
    if (kind === LINKS_KIND) {
      return `Started a game of ${LINKS_NAME}`;
    }
    if (kind === SPRINT_KIND) {
      return `Started a game of ${SPRINT_NAME}`;
    }
    if (kind === SUDOKU_KIND) {
      return `Started a game of ${SUDOKU_NAME}`;
    }
    if (kind === WORD_BOMB_KIND) {
      return `Started a game of ${WORD_BOMB_NAME}`;
    }
    if (kind === QUICK_DRAW_KIND) {
      return `Started a game of ${QUICK_DRAW_NAME}`;
    }
    return `Started a game of ${level.charAt(0).toUpperCase()}${level.slice(1)} Trivia`;
  }
  const question = type === "text" ? pollQuestion(message.poll) : null;
  if (question !== null) {
    return shortened(`Poll: ${question}`);
  }
  if (typeof message.text === "string" && message.text.trim().length > 0) {
    return shortened(message.text.trim());
  }
  return "New message";
}

export function notificationTitle(chat: ChatPayload, senderName?: string): string {
  if (typeof chat.title === "string" && chat.title.trim().length > 0) {
    return chat.title.trim();
  }
  if (typeof senderName === "string" && senderName.trim().length > 0) {
    return senderName.trim();
  }
  return "Yak Yak";
}

/** A one-to-one chat has no title and isn't marked as a group. */
export function isDirectChat(chat: ChatPayload): boolean {
  return chat.isGroup !== true && !(typeof chat.title === "string" && chat.title.trim().length > 0);
}

/** What the notification needs to show the sender's picture. */
export interface SenderPicture {
  photoURL?: string;
  color?: string;
}

/**
 * From the sender's public profile. People write their own profile, so only a photo in this
 * app's storage counts: a push must not make phones load any other address.
 */
export function senderPicture(profile: Record<string, unknown> | undefined): SenderPicture {
  const {photoURL, avatarColor} = profile ?? {};
  const picture: SenderPicture = {};
  if (typeof photoURL === "string" && URL.canParse(photoURL)) {
    const {protocol, hostname} = new URL(photoURL);
    if (protocol === "https:" && hostname === "firebasestorage.googleapis.com") {
      picture.photoURL = photoURL;
    }
  }
  if (typeof avatarColor === "string" && /^#[0-9A-Fa-f]{6}$/.test(avatarColor)) {
    picture.color = avatarColor;
  }
  return picture;
}

export function notificationCopy(
  chat: ChatPayload,
  message: ChatMessagePayload,
  senderName?: string,
): {title: string; body: string} {
  const preview = notificationBody(message);
  const sender = typeof senderName === "string" ? senderName.trim() : "";
  if (!isDirectChat(chat)) {
    return {
      title: notificationTitle(chat, sender),
      body: sender.length > 0 ? `${sender}: ${preview}` : preview,
    };
  }
  return {
    title: sender.length > 0 ? sender : notificationTitle(chat, sender),
    body: preview,
  };
}

/**
 * What people mentioned in a group read instead of `notificationCopy`: "Brenda mentioned you in
 * Family" and the message. One-to-one chats have no mentions, so undefined.
 */
export function mentionCopy(
  chat: ChatPayload,
  message: ChatMessagePayload,
  senderName?: string,
): {title: string; body: string} | undefined {
  if (isDirectChat(chat)) {
    return undefined;
  }
  const sender = typeof senderName === "string" ? senderName.trim() : "";
  const group = typeof chat.title === "string" ? chat.title.trim() : "";
  const place = group.length > 0 ? ` in ${group}` : "";
  return {
    title: sender.length > 0 ? `${sender} mentioned you${place}` : `You were mentioned${place}`,
    body: notificationBody(message),
  };
}

export function stringList(value: unknown): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return value.filter((item): item is string => typeof item === "string" && item.length > 0);
}

/** Accepts the M0 token list or the M1+ fcmTokens map of deviceId -> token. */
export function tokenList(value: unknown): string[] {
  return tokenEntries("unknown", value).map((entry) => entry.token);
}

export function tokenEntries(uid: string, value: unknown): DeviceToken[] {
  if (Array.isArray(value)) {
    return stringList(value).map((token, index) => ({
      uid,
      deviceId: `legacy-${index}`,
      token,
    }));
  }
  if (value && typeof value === "object") {
    const entries: DeviceToken[] = [];
    for (const [deviceId, token] of Object.entries(value as Record<string, unknown>)) {
      if (deviceId.length > 0 && typeof token === "string" && token.length > 0) {
        entries.push({uid, deviceId, token});
      }
    }
    return entries;
  }
  return [];
}

export function uniqueTokens(entries: DeviceToken[]): DeviceToken[] {
  const seen = new Set<string>();
  const unique: DeviceToken[] = [];
  for (const entry of entries) {
    if (seen.has(entry.token)) {
      continue;
    }
    seen.add(entry.token);
    unique.push(entry);
  }
  return unique;
}

/** Chat fields unreadChatCount needs, so the query can skip the rest. */
export const UNREAD_FIELDS = [
  "lastMessageAt", "lastMessageSenderId", "lastReadAt", "markedUnreadAt", "hiddenAt", "mutedBy",
];

/** Compares Firestore Timestamps to the nanosecond; undefined when either isn't one. */
function isLater(a: unknown, b: unknown): boolean | undefined {
  const parts = (value: unknown): [number, number] | undefined => {
    const {seconds, nanoseconds} = (value ?? {}) as {seconds?: unknown; nanoseconds?: unknown};
    return typeof seconds === "number" && typeof nanoseconds === "number"
      ? [seconds, nanoseconds]
      : undefined;
  };
  const left = parts(a);
  const right = parts(b);
  if (!left || !right) {
    return undefined;
  }
  return left[0] === right[0] ? left[1] > right[1] : left[0] > right[0];
}

/**
 * The app icon badge: how many of a person's chats are unread, leaving out muted ones. A chat
 * they marked unread after they last read it counts too, whoever wrote last. One they deleted
 * from their list doesn't count until its next message.
 * Keep in step with ReadReceiptLogic.badgeCount in the iOS app, which sets the badge
 * while the app is running.
 */
export function unreadChatCount(chats: Array<Record<string, unknown>>, uid: string): number {
  return chats.filter((chat) => {
    if (!chat.lastMessageAt || mutedUids(chat.mutedBy).has(uid)) {
      return false;
    }
    const hiddenAt = (chat.hiddenAt as Record<string, unknown> | null | undefined)?.[uid];
    if (hiddenAt && isLater(chat.lastMessageAt, hiddenAt) === false) {
      return false;
    }
    const readAt = (chat.lastReadAt as Record<string, unknown> | null | undefined)?.[uid];
    const markedAt = (chat.markedUnreadAt as Record<string, unknown> | null | undefined)?.[uid];
    if (markedAt && (isLater(markedAt, readAt) ?? true)) {
      return true;
    }
    if (chat.lastMessageSenderId === uid) {
      return false;
    }
    return isLater(chat.lastMessageAt, readAt) ?? true;
  }).length;
}

/** Android channel for mentions in muted chats: they alert, but add no dot to the icon. */
const MUTED_CHANNEL = "messages_muted";

/**
 * Names an Android notification after its chat, so the app can clear it once the chat is
 * read. Leave `sentAtMs` out for join requests, which only opening the chat clears. Event
 * reminders get no tag, because the chat doesn't show them. `id` keeps notifications from
 * replacing each other. Keep the same as ChatNotificationTag in the Android app.
 */
export function chatNotificationTag(chatId: string, sentAtMs: number | undefined, id: string): string {
  return `chat/${chatId}/${sentAtMs ?? "-"}/${id}`;
}

/** One message per device, because the badge differs from person to person. */
export function buildPushMessages(input: {
  devices: DeviceToken[];
  /** uid -> unread chats. */
  badges: Map<string, number>;
  /** uid -> sound file name. Anyone missing hears the iPhone's own sound. */
  sounds?: Map<string, string>;
  title: string;
  body: string;
  /** Replaces the title and body for the people the message mentions. */
  mention?: {uids: Set<string>; title: string; body: string};
  chatId: string;
  messageId: string;
  /** The iOS app plays this person's sound while it is open. */
  senderId: string;
  /** When the message was saved, on the server's clock like lastReadAt. */
  sentAtMs?: number;
  /** The chat's mutedBy map. */
  mutedBy?: unknown;
  type?: unknown;
  /** Only for one-to-one chats. */
  directSender?: SenderPicture;
}): PushMessage[] {
  const type = isMessageType(input.type) ? input.type : "text";
  const direct = input.directSender;
  const muted = mutedUids(input.mutedBy);
  const tag = chatNotificationTag(input.chatId, input.sentAtMs, input.messageId);
  return input.devices.map(({uid, token}) => {
    const badge = input.badges.get(uid);
    const {title, body} = input.mention?.uids.has(uid) ? input.mention : input;
    return {
      token,
      notification: {title, body},
      data: {
        chatId: input.chatId,
        messageId: input.messageId,
        senderId: input.senderId,
        type,
        ...(direct === undefined ? {} : {
          directMessage: "true",
          ...(direct.photoURL === undefined ? {} : {senderPhotoURL: direct.photoURL}),
          ...(direct.color === undefined ? {} : {senderColor: direct.color}),
        }),
      },
      android: {
        priority: "high",
        notification: {channelId: muted.has(uid) ? MUTED_CHANNEL : "messages", sound: "default", tag},
      },
      apns: {
        payload: {
          aps: {
            alert: {title, body},
            sound: input.sounds?.get(uid) ?? SYSTEM_SOUND,
            category: MESSAGE_CATEGORY,
            ...(badge === undefined ? {} : {badge, contentAvailable: true}),
            ...(direct === undefined ? {} : {mutableContent: true, threadId: input.chatId}),
          },
        },
      },
    };
  });
}

export function isStaleTokenError(code: unknown): boolean {
  return typeof code === "string" && STALE_TOKEN_CODES.has(code);
}

export function staleTokensFromResponses(
  entries: DeviceToken[],
  responses: Array<{success: boolean; error?: {code?: string} | null}>,
): DeviceToken[] {
  const stale: DeviceToken[] = [];
  for (let index = 0; index < entries.length; index += 1) {
    const response = responses[index];
    if (!response || response.success) {
      continue;
    }
    if (isStaleTokenError(response.error?.code)) {
      stale.push(entries[index]);
    }
  }
  return stale;
}

export function groupTokensByUid(entries: DeviceToken[]): Record<string, DeviceToken[]> {
  const grouped: Record<string, DeviceToken[]> = {};
  for (const entry of entries) {
    grouped[entry.uid] = grouped[entry.uid] ?? [];
    grouped[entry.uid].push(entry);
  }
  return grouped;
}
