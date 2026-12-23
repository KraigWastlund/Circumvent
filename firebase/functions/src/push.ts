export type MessageType = "text" | "image" | "video" | "audio";

export type Tapback = "thumbsUp" | "heart" | "laugh";

export interface ChatMessagePayload {
  senderId?: unknown;
  type?: unknown;
  text?: unknown;
}

export interface ChatPayload {
  memberIds?: unknown;
  title?: unknown;
  isGroup?: unknown;
  mutedBy?: unknown;
}

export interface DeviceToken {
  uid: string;
  deviceId: string;
  token: string;
}

export interface MulticastPayload {
  tokens: string[];
  notification: {title: string; body: string};
  data: {chatId: string; messageId: string; type: string};
  android: {
    priority: "high";
    notification: {channelId: string; sound: string};
  };
  apns: {
    payload: {
      aps: {
        alert: {title: string; body: string};
        sound: string;
        badge: number;
      };
    };
  };
}

const TAPBACK_EMOJI: Record<Tapback, string> = {
  thumbsUp: "👍",
  heart: "❤️",
  laugh: "😂",
};

const STALE_TOKEN_CODES = new Set([
  "messaging/registration-token-not-registered",
  "messaging/invalid-registration-token",
  "messaging/invalid-argument",
]);

export function isMessageType(value: unknown): value is MessageType {
  return value === "text" || value === "image" || value === "video" || value === "audio";
}

export function isTapback(value: unknown): value is Tapback {
  return value === "thumbsUp" || value === "heart" || value === "laugh";
}

export function tapbackEmoji(tapback: Tapback): string {
  return TAPBACK_EMOJI[tapback];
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
  if (typeof message.text === "string" && message.text.trim().length > 0) {
    const trimmed = message.text.trim();
    return trimmed.length > 120 ? `${trimmed.slice(0, 117)}...` : trimmed;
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

export function notificationCopy(
  chat: ChatPayload,
  message: ChatMessagePayload,
  senderName?: string,
): {title: string; body: string} {
  const preview = notificationBody(message);
  const sender = typeof senderName === "string" ? senderName.trim() : "";
  const isGroup = chat.isGroup === true
    || (typeof chat.title === "string" && chat.title.trim().length > 0);
  if (isGroup) {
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

export function buildMulticastPayload(input: {
  tokens: string[];
  title: string;
  body: string;
  chatId: string;
  messageId: string;
  type?: unknown;
}): MulticastPayload {
  const type = isMessageType(input.type) ? input.type : "text";
  return {
    tokens: input.tokens,
    notification: {title: input.title, body: input.body},
    data: {
      chatId: input.chatId,
      messageId: input.messageId,
      type,
    },
    android: {
      priority: "high",
      notification: {channelId: "messages", sound: "default"},
    },
    apns: {
      payload: {
        aps: {
          alert: {title: input.title, body: input.body},
          sound: "default",
          badge: 1,
        },
      },
    },
  };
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

export interface SendFailure {
  uid: string;
  deviceId: string;
  code: string;
  message: string;
}

/** One loggable entry per failed send. Leaves the token out, since it can be used to push. */
export function sendFailures(
  entries: DeviceToken[],
  responses: Array<{success: boolean; error?: {code?: string; message?: string} | null}>,
): SendFailure[] {
  return entries.flatMap(({uid, deviceId}, index) => {
    const response = responses[index];
    if (!response || response.success) {
      return [];
    }
    return [{
      uid,
      deviceId,
      code: response.error?.code ?? "unknown",
      message: response.error?.message ?? "",
    }];
  });
}

export function groupTokensByUid(entries: DeviceToken[]): Record<string, DeviceToken[]> {
  const grouped: Record<string, DeviceToken[]> = {};
  for (const entry of entries) {
    grouped[entry.uid] = grouped[entry.uid] ?? [];
    grouped[entry.uid].push(entry);
  }
  return grouped;
}
