/**
 * Which sound a new-message push plays.
 *
 * alertSoundSettings/{uid} holds one person's choices: `chatSounds` (chatId -> file name),
 * `defaultSound` for every other chat, and `customSounds`, the sounds they made. A choice is a
 * file name in the app's Library/Sounds folder, or "default" for the iPhone's own sound. iOS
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

/** The person's sound for this chat, then their default, then the iPhone's. */
export function alertSoundFor(settings: unknown, chatId: string): string {
  const {chatSounds, defaultSound, customSounds} = record(settings);
  const custom = record(customSounds);
  for (const choice of [own(record(chatSounds), chatId), defaultSound]) {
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
