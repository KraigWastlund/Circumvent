/**
 * Which sound a new-message push plays.
 *
 * alertSoundSettings/{uid} holds one person's choices: `personSounds` (sender uid -> sounds),
 * `chatPersonSounds` (chatId -> sender uid -> sounds) for one chat only, `chatSounds` (chatId ->
 * file name), `defaultSound` for everything else, and `customSounds`, the sounds they made. A
 * person's sounds are {background, foreground}: pushes use only `background`, and the app itself
 * plays `foreground` while it is open. A choice is a file name in the app's Library/Sounds folder, or "default" for the iPhone's own sound. iOS
 * plays its own sound when the file isn't on the phone (yet).
 */

/** The iPhone's own notification sound, as APNs calls it. */
export const SYSTEM_SOUND = "default";

/** Keep the same as isValidAlertSound in firestore.rules and AlertSound.isValidChoice in the iOS app. */
const SOUND_FILE = /^[A-Za-z0-9_-]{1,80}\.(caf|wav|aiff)$/;
/** Sounds a person made themselves; catalog files never start with this. */
const CUSTOM_PREFIX = "custom-";

function record(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : {};
}

function own(values: Record<string, unknown>, key: string): unknown {
  return Object.hasOwn(values, key) ? values[key] : undefined;
}

/**
 * The recipient's sound for this sender in this chat, then for this sender anywhere, then for the
 * chat, then their default, then the iPhone's. Keep the order the same as
 * AlertSoundSettings.sound(from:in:) in the iOS app.
 */
export function alertSoundFor(settings: unknown, chatId: string, senderId: string): string {
  const {personSounds, chatPersonSounds, chatSounds, defaultSound, customSounds} = record(settings);
  const custom = record(customSounds);
  const inThisChat = record(own(record(chatPersonSounds), chatId));
  for (const choice of [
    own(record(own(inThisChat, senderId)), "background"),
    own(record(own(record(personSounds), senderId)), "background"),
    own(record(chatSounds), chatId),
    defaultSound,
  ]) {
    if (choice === SYSTEM_SOUND) {
      return SYSTEM_SOUND;
    }
    if (typeof choice !== "string" || !SOUND_FILE.test(choice)) {
      continue;
    }
    if (choice.startsWith(CUSTOM_PREFIX) && !Object.hasOwn(custom, choice)) {
      continue; // Deleted.
    }
    return choice;
  }
  return SYSTEM_SOUND;
}
