/**
 * The name people see for someone in a chat: the one they chose for that chat
 * (memberDisplayNames in the chat), else the optional Display Name of their profile
 * (chatDisplayName), else their profile name. ChatDisplayName.swift does the same in the app.
 */

function clean(value: unknown): string {
  return typeof value === "string" ? value.trim() : "";
}

/** The name `uid` chose for this chat only, or "". */
export function nameInChat(uid: string, chat: {memberDisplayNames?: unknown} | undefined): string {
  const names = chat?.memberDisplayNames;
  return names && typeof names === "object" && Object.hasOwn(names, uid)
    ? clean((names as Record<string, unknown>)[uid])
    : "";
}

/** The name on a publicProfiles or users document to show in chats, or "". */
export function profileChatName(profile: Record<string, unknown> | undefined): string {
  return clean(profile?.chatDisplayName) || clean(profile?.displayName);
}
