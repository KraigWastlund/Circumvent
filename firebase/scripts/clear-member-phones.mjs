// Removes the phone numbers stored in chats (chats/{chatId}.memberPhones), issue #62.
// Run once, after the Firestore rules that make memberPhones optional are deployed.
// Safe to run again. Only counts are printed, never numbers or names.
//
//   node firebase/scripts/clear-member-phones.mjs --project circumvent-ktw            (count only)
//   node firebase/scripts/clear-member-phones.mjs --project circumvent-ktw --apply
//
// Signs in with `gcloud auth print-access-token`. With FIRESTORE_EMULATOR_HOST set it uses
// the emulator instead.
import {execFileSync} from "node:child_process";

const args = process.argv.slice(2);
const project = args[args.indexOf("--project") + 1];
const apply = args.includes("--apply");
if (!args.includes("--project") || !project || project.startsWith("--")) {
  console.error("Usage: node clear-member-phones.mjs --project <id> [--apply]");
  process.exit(1);
}

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const api = `${emulator ? `http://${emulator}` : "https://firestore.googleapis.com"}/v1/`;
const token = emulator
  ? "owner"
  : execFileSync("gcloud", ["auth", "print-access-token"], {encoding: "utf8"}).trim();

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

const isPhone = (value) => /^\+[0-9]+$/.test(value.stringValue ?? "");

let chats = 0;
let withPhones = 0;
let cleared = 0;
let failed = 0;
let pageToken = "";
do {
  const query = new URLSearchParams({pageSize: "300", "mask.fieldPaths": "memberPhones"});
  if (pageToken) query.set("pageToken", pageToken);
  const page = await call(`projects/${project}/databases/(default)/documents/chats?${query}`);
  for (const chat of page.documents ?? []) {
    chats += 1;
    const phones = chat.fields?.memberPhones;
    if (!phones) continue;
    const entries = Object.entries(phones.mapValue?.fields ?? {});
    // Anything that isn't a number (such as a "Deleted account" label) stays.
    const kept = entries.filter(([, value]) => !isPhone(value));
    if (kept.length === entries.length && entries.length > 0) continue;
    withPhones += 1;
    if (!apply) continue;
    // Only memberPhones is written, and only if the chat hasn't changed since it was read.
    const fields = kept.length > 0
      ? {memberPhones: {mapValue: {fields: Object.fromEntries(kept)}}}
      : {};
    try {
      await call(`projects/${project}/databases/(default)/documents:commit`, {
        method: "POST",
        body: JSON.stringify({writes: [{
          update: {name: chat.name, fields},
          updateMask: {fieldPaths: ["memberPhones"]},
          currentDocument: {updateTime: chat.updateTime},
        }]}),
      });
      cleared += 1;
    } catch (error) {
      failed += 1;
      console.error(`One chat was not cleared (HTTP ${error.status ?? "error"}).`);
    }
  }
  pageToken = page.nextPageToken ?? "";
} while (pageToken);

console.log(`${chats} chats, ${withPhones} with stored memberPhones, ${cleared} cleared, ${failed} failed.`);
if (!apply && withPhones > 0) console.log("Nothing was changed. Add --apply to clear them.");
if (failed > 0) {
  console.error("Run it again to finish the rest.");
  process.exit(1);
}
