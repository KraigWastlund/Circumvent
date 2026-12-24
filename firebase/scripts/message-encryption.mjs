// Message text encryption, issue #150. See "Encrypted messages" in the README.
//
//   node firebase/scripts/message-encryption.mjs status --project circumvent-ktw   (is it on, what is still plain)
//   node firebase/scripts/message-encryption.mjs enable --project circumvent-ktw   (apps and server start encrypting)
//   node firebase/scripts/message-encryption.mjs disable --project circumvent-ktw   (new messages are plain again)
//   node firebase/scripts/message-encryption.mjs migrate --project circumvent-ktw --apply   (encrypt what is stored)
//   node firebase/scripts/message-encryption.mjs reports --project circumvent-ktw   (show reports, readable)
//
// Turn it on only when everyone's app can read encrypted messages: older versions show the
// encrypted text. Every command can be run again. Only "reports" prints what people wrote.
//
// Signs in with `gcloud auth print-access-token`, and gets the key from Secret Manager. Needs
// `npm --prefix firebase/functions run build` first. With FIRESTORE_EMULATOR_HOST set it uses
// the emulator and the MESSAGE_KEY environment variable instead.
import {execFileSync} from "node:child_process";
import {createRequire} from "node:module";

const require = createRequire(import.meta.url);
const {chatKey, readableMessage, sealedMessageFields, sealedPreview} =
  require("../functions/lib/messageCrypto.js");

const args = process.argv.slice(2);
const command = args[0];
const project = args.includes("--project") ? args[args.indexOf("--project") + 1] : undefined;
const apply = args.includes("--apply");
if (!["status", "enable", "disable", "migrate", "reports"].includes(command) || !project || project.startsWith("--")) {
  console.error("Usage: node message-encryption.mjs status|enable|disable|migrate|reports --project <id> [--apply]");
  process.exit(1);
}

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const root = `projects/${project}/databases/(default)/documents`;
const api = `${emulator ? `http://${emulator}` : "https://firestore.googleapis.com"}/v1/`;
const gcloud = (...params) => execFileSync("gcloud", params, {encoding: "utf8"}).trim();
const token = emulator ? "owner" : gcloud("auth", "print-access-token");

let master;
function masterKey() {
  master ??= emulator
    ? process.env.MESSAGE_KEY ?? ""
    : gcloud("secrets", "versions", "access", "latest", "--secret=MESSAGE_KEY", `--project=${project}`);
  return master;
}

async function call(path, options = {}) {
  const response = await fetch(api + path, {
    ...options,
    headers: {
      "Authorization": `Bearer ${token}`,
      "Content-Type": "application/json",
      ...(emulator ? {} : {"x-goog-user-project": project}),
    },
  });
  if (!response.ok) {
    const error = new Error(`${response.status} ${await response.text()}`);
    error.status = response.status;
    throw error;
  }
  return response.json();
}

async function* documents(path, fields = []) {
  let pageToken = "";
  do {
    const query = new URLSearchParams({pageSize: "300"});
    for (const field of fields) query.append("mask.fieldPaths", field);
    if (pageToken) query.set("pageToken", pageToken);
    const page = await call(`${root}/${path}?${query}`);
    yield* page.documents ?? [];
    pageToken = page.nextPageToken ?? "";
  } while (pageToken);
}

function decode(value) {
  if (value.mapValue) return decodeFields(value.mapValue.fields);
  if (value.arrayValue) return (value.arrayValue.values ?? []).map(decode);
  return value.nullValue === null ? null : Object.values(value)[0];
}

function decodeFields(fields = {}) {
  return Object.fromEntries(Object.entries(fields).map(([name, value]) => [name, decode(value)]));
}

/** Only what encrypted fields contain: strings, lists and maps. */
function encode(value) {
  if (typeof value === "string") return {stringValue: value};
  if (Array.isArray(value)) return {arrayValue: {values: value.map(encode)}};
  if (value && typeof value === "object") {
    return {mapValue: {fields: Object.fromEntries(Object.entries(value).map(([name, item]) => [name, encode(item)]))}};
  }
  throw new Error("Unexpected value.");
}

const idOf = (document) => document.name.slice(document.name.lastIndexOf("/") + 1);

async function isOn() {
  try {
    return decodeFields((await call(`${root}/config/messageEncryption`)).fields).enabled === true;
  } catch (error) {
    if (error.status === 404) return false;
    throw error;
  }
}

async function setOn(enabled) {
  if (enabled) chatKey(masterKey(), "check"); // Fails when the key is missing or malformed.
  await call(`${root}/config/messageEncryption`, {
    method: "PATCH",
    body: JSON.stringify({fields: {enabled: {booleanValue: enabled}}}),
  });
  console.log(`Message encryption is ${enabled ? "on" : "off"}.`);
}

let plain = 0;
let changed = 0;
let failed = 0;

/** Writes only `paths` of `fields`, and only if the document hasn't changed since it was read. */
async function write(document, fields, paths = Object.keys(fields)) {
  plain += 1;
  if (!apply) return;
  try {
    await call(`${root}:commit`, {
      method: "POST",
      body: JSON.stringify({writes: [{
        update: {name: document.name, fields: encode(fields).mapValue.fields},
        updateMask: {fieldPaths: paths},
        currentDocument: {updateTime: document.updateTime},
      }]}),
    });
    changed += 1;
  } catch (error) {
    failed += 1;
    console.error(`One document was not changed (HTTP ${error.status ?? "error"}).`);
  }
}

async function encryptStored() {
  let messages = 0;
  for await (const chat of documents("chats", ["lastMessageText"])) {
    const chatId = idOf(chat);
    const key = () => chatKey(masterKey(), chatId);
    const preview = sealedPreview(decodeFields(chat.fields).lastMessageText, key);
    if (preview) await write(chat, {lastMessageText: preview});
    for await (const message of documents(`chats/${chatId}/messages`, ["type", "text", "gif", "poll"])) {
      messages += 1;
      const fields = sealedMessageFields(decodeFields(message.fields), key);
      if (fields) await write(message, fields);
    }
  }
  for await (const report of documents("reports", ["chat", "message"])) {
    const {chat, message} = decodeFields(report.fields);
    const fields = message && sealedMessageFields(message, () => chatKey(masterKey(), chat.id));
    if (fields) await write(report, {message: {text: fields.text}}, ["message.text"]);
  }
  console.log(`${messages} messages read. ${plain} messages, previews and reports with plain text, `
    + `${changed} encrypted, ${failed} failed.`);
  if (failed > 0) {
    console.error("Run it again to finish the rest.");
    process.exit(1);
  }
}

async function showReports() {
  for await (const document of documents("reports")) {
    const report = decodeFields(document.fields);
    if (report.message) {
      report.message = readableMessage(report.message, () => chatKey(masterKey(), report.chat.id));
    }
    console.log(`\nReport ${idOf(document)}\n${JSON.stringify(report, null, 2)}`);
  }
}

if (command === "enable" || command === "disable") {
  await setOn(command === "enable");
} else if (command === "reports") {
  await showReports();
} else {
  const on = await isOn();
  console.log(`Message encryption is ${on ? "on" : "off"}.`);
  if (command === "migrate" && apply && !on) {
    console.error("Turn it on first, once everyone has a version that can read encrypted messages.");
    process.exit(1);
  }
  if (command === "status" && apply) {
    console.error("status changes nothing. Use migrate --apply.");
    process.exit(1);
  }
  await encryptStored();
  if (command === "migrate" && !apply && plain > 0) console.log("Nothing was changed. Add --apply to encrypt them.");
}
