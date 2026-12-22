export type MessageType = "text" | "image" | "video";

export type Tapback = "thumbsUp" | "heart" | "laugh";

export interface ChatMessagePayload {
  senderId?: unknown;
  type?: unknown;
  text?: unknown;
}

export interface ChatPayload {
  memberIds?: unknown;
  title?: unknown;
}

const TAPBACK_EMOJI: Record<Tapback, string> = {
  thumbsUp: "👍",
  heart: "❤️",
  laugh: "😂",
};

export function isMessageType(value: unknown): value is MessageType {
  return value === "text" || value === "image" || value === "video";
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

export function notificationBody(message: ChatMessagePayload): string {
  const type = isMessageType(message.type) ? message.type : "text";
  if (type === "image") {
    return "Sent a photo";
  }
  if (type === "video") {
    return "Sent a video";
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
  return "Circumvent";
}

export function stringList(value: unknown): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return value.filter((item): item is string => typeof item === "string" && item.length > 0);
}

/** Accepts the M0 token list or the M1+ fcmTokens map of deviceId -> token. */
export function tokenList(value: unknown): string[] {
  if (Array.isArray(value)) {
    return stringList(value);
  }
  if (value && typeof value === "object") {
    return stringList(Object.values(value as Record<string, unknown>));
  }
  return [];
}
