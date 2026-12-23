/**
 * Message text is stored encrypted, so the Firebase console shows no readable messages.
 *
 * The secret MESSAGE_KEY is the master key. Every chat has its own key, worked out from the
 * master key and the chat's id, and the getChatKeys function gives members the keys of their
 * chats. This isn't end-to-end encryption: whoever can read the secret can read the messages.
 *
 * Stored form: "yy1:" + base64(12-byte nonce + AES-256-GCM ciphertext + 16-byte tag). Text
 * without that form is from before encryption and is read as it is.
 * Keep the same as MessageCipher.swift in the iOS app and isSealedText in firestore.rules.
 */
import {createCipheriv, createDecipheriv, hkdfSync, randomBytes} from "node:crypto";
import {requireAuthUid, type CallableRequestLike} from "./members";

type Data = Record<string, unknown>;

const PREFIX = "yy1:";
const NONCE_BYTES = 12;
const TAG_BYTES = 16;
const KEY_BYTES = 32;

/** The rules let someone in a blocked 1:1 chat write only exactly this preview. */
const DELETED_PREVIEW = "Message deleted";

/** The key of one chat. `masterKey` is the secret: 32 bytes in base64. */
export function chatKey(masterKey: string, chatId: string): Buffer {
  const master = Buffer.from(masterKey.trim(), "base64");
  if (master.length !== KEY_BYTES) {
    throw new Error("MESSAGE_KEY must be 32 bytes in base64.");
  }
  return Buffer.from(hkdfSync("sha256", master, Buffer.alloc(0), `yakyak/chat-text/1/${chatId}`, KEY_BYTES));
}

export function isSealed(value: unknown): value is string {
  if (typeof value !== "string" || !value.startsWith(PREFIX)) {
    return false;
  }
  const encoded = value.slice(PREFIX.length);
  const bytes = Buffer.from(encoded, "base64");
  return bytes.length >= NONCE_BYTES + TAG_BYTES && bytes.toString("base64") === encoded;
}

export function seal(text: string, key: Buffer): string {
  const nonce = randomBytes(NONCE_BYTES);
  const cipher = createCipheriv("aes-256-gcm", key, nonce);
  const sealed = Buffer.concat([nonce, cipher.update(text, "utf8"), cipher.final(), cipher.getAuthTag()]);
  return PREFIX + sealed.toString("base64");
}

/** Null when the text was changed or belongs to another chat. */
export function unseal(value: string, key: Buffer): string | null {
  const bytes = Buffer.from(value.slice(PREFIX.length), "base64");
  try {
    const decipher = createDecipheriv("aes-256-gcm", key, bytes.subarray(0, NONCE_BYTES), {
      authTagLength: TAG_BYTES,
    });
    decipher.setAuthTag(bytes.subarray(-TAG_BYTES));
    return Buffer.concat([
      decipher.update(bytes.subarray(NONCE_BYTES, -TAG_BYTES)),
      decipher.final(),
    ]).toString("utf8");
  } catch {
    return null;
  }
}

function isPlain(value: unknown): value is string {
  return typeof value === "string" && value.length > 0 && !isSealed(value);
}

function pollParts(poll: unknown): {question: unknown; options: unknown[]} | null {
  if (poll === null || typeof poll !== "object") {
    return null;
  }
  const {question, options} = poll as {question?: unknown; options?: unknown};
  return Array.isArray(options) ? {question, options} : null;
}

/**
 * The fields of a message that still have to be encrypted, encrypted; null when there are
 * none. GIFs always say "GIF", and system lines aren't written by anyone.
 */
export function sealedMessageFields(message: Data | undefined, key: () => Buffer): Data | null {
  if (!message || message.type !== "text" || message.gif) {
    return null;
  }
  const fields: Data = {};
  if (isPlain(message.text)) {
    fields.text = seal(message.text, key());
  }
  const poll = pollParts(message.poll);
  if (poll && [poll.question, ...poll.options].some(isPlain)) {
    const sealPart = (part: unknown) => isPlain(part) ? seal(part, key()) : part;
    fields.poll = {question: sealPart(poll.question), options: poll.options.map(sealPart)};
  }
  return Object.keys(fields).length > 0 ? fields : null;
}

/** The chat list preview, encrypted; null when it already is or there is nothing to hide. */
export function sealedPreview(preview: unknown, key: () => Buffer): string | null {
  return isPlain(preview) && preview !== DELETED_PREVIEW ? seal(preview, key()) : null;
}

/** The message with readable text. What can't be decrypted is left out. */
export function readableMessage<T extends object>(message: T, key: () => Buffer): T {
  const {text, poll} = message as {text?: unknown; poll?: unknown};
  const readable = {...message} as Data;
  if (isSealed(text)) {
    readable.text = unseal(text, key()) ?? undefined;
  }
  const parts = pollParts(poll);
  if (parts && [parts.question, ...parts.options].some(isSealed)) {
    const open = (part: unknown) => isSealed(part) ? unseal(part, key()) : part;
    readable.poll = {question: open(parts.question), options: parts.options.map(open)};
  }
  return readable as T;
}

export interface ChatKeysResponse {
  /** chatId -> key in base64, for every chat the caller is in. */
  keys: Record<string, string>;
  /** Whether apps should encrypt what they write. Off until everyone's app can read it. */
  encrypt: boolean;
}

export async function handleGetChatKeys(request: CallableRequestLike, deps: {
  listChatIds(uid: string): Promise<string[]>;
  isEncryptionOn(): Promise<boolean>;
  masterKey(): string;
}): Promise<ChatKeysResponse> {
  const uid = requireAuthUid(request);
  const [chatIds, encrypt] = await Promise.all([deps.listChatIds(uid), deps.isEncryptionOn()]);
  const master = deps.masterKey();
  return {
    keys: Object.fromEntries(chatIds.map((id) => [id, chatKey(master, id).toString("base64")])),
    encrypt,
  };
}
