// Puts the alert sounds in firebase/alertSounds on the server, where the app finds them without
// a new build. To add, replace, rename or remove one, change the files and catalog.json there
// (catalog.json also sets the order) and run this again. Unchanged sounds aren't uploaded again.
//
// Files must be .wav, .caf or .aiff, in Linear PCM, IMA4, µ-law or a-law, and under 30 seconds:
//   afconvert -f caff -d LEI16@44100 -c 1 in.m4a out.caf
//
//   node firebase/scripts/publish-alert-sounds.mjs --project circumvent-ktw            (shows what would change)
//   node firebase/scripts/publish-alert-sounds.mjs --project circumvent-ktw --apply
//
// Signs in with `gcloud auth print-access-token`. With FIRESTORE_EMULATOR_HOST and
// FIREBASE_STORAGE_EMULATOR_HOST set it uses the emulators instead.
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFileSync} from "node:fs";

const args = process.argv.slice(2);
const project = args[args.indexOf("--project") + 1];
const apply = args.includes("--apply");
if (!args.includes("--project") || !project || project.startsWith("--")) {
  console.error("Usage: node publish-alert-sounds.mjs --project <id> [--apply]");
  process.exit(1);
}

const firestoreEmulator = process.env.FIRESTORE_EMULATOR_HOST;
const storageEmulator = process.env.FIREBASE_STORAGE_EMULATOR_HOST;
if (Boolean(firestoreEmulator) !== Boolean(storageEmulator)) {
  console.error("Set both emulator hosts, or neither.");
  process.exit(1);
}
const firestore = `${firestoreEmulator ? `http://${firestoreEmulator}` : "https://firestore.googleapis.com"}/v1/`
  + `projects/${project}/databases/(default)/documents/alertSounds`;
const storage = storageEmulator ? `http://${storageEmulator}` : "https://storage.googleapis.com";
const bucket = `${project}.firebasestorage.app`;
const token = firestoreEmulator
  ? "owner"
  : execFileSync("gcloud", ["auth", "print-access-token"], {encoding: "utf8"}).trim();

async function call(url, options = {}) {
  const response = await fetch(url, {
    ...options,
    headers: {
      "Authorization": `Bearer ${token}`,
      ...(firestoreEmulator ? {} : {"x-goog-user-project": project}),
      ...options.headers,
    },
  });
  if (!response.ok) {
    throw new Error(`${options.method ?? "GET"} ${url}: ${response.status} ${await response.text()}`);
  }
  return response;
}

const TYPES = {wav: "audio/wav", caf: "audio/x-caf", aiff: "audio/aiff"};
const folder = new URL("../alertSounds/", import.meta.url);
const sounds = JSON.parse(readFileSync(new URL("catalog.json", folder), "utf8")).map(({file, name}, order) => {
  // Same as AlertSound.isValidChoice in the iOS app. "custom-" is for sounds people make.
  if (!/^[A-Za-z0-9_-]{1,80}\.(caf|wav|aiff)$/.test(file) || file.startsWith("custom-") || !name) {
    throw new Error(`Bad entry in catalog.json: ${file}`);
  }
  const data = readFileSync(new URL(file, folder));
  return {file, name, order, data, version: createHash("sha256").update(data).digest("hex").slice(0, 16)};
});

const current = new Map(((await (await call(`${firestore}?pageSize=300`)).json()).documents ?? [])
  .map((doc) => [doc.name.split("/").pop(), doc.fields]));

for (const {file, name, order, data, version} of sounds) {
  const old = current.get(file);
  current.delete(file);
  const isNewFile = old?.version?.stringValue !== version;
  if (!isNewFile && old.name?.stringValue === name && old.order?.integerValue === String(order)) continue;
  console.log(`${old ? "Update" : "Add"} ${file} (${name})`);
  if (!apply) continue;
  // The file first: apps download it as soon as the document changes.
  if (isNewFile) {
    await call(`${storage}/upload/storage/v1/b/${bucket}/o?uploadType=media&name=${encodeURIComponent(`alertSounds/${file}`)}`, {
      method: "POST",
      headers: {"Content-Type": TYPES[file.split(".").pop()]},
      body: data,
    });
  }
  await call(`${firestore}/${file}`, {
    method: "PATCH",
    headers: {"Content-Type": "application/json"},
    body: JSON.stringify({fields: {
      name: {stringValue: name},
      order: {integerValue: String(order)},
      version: {stringValue: version},
    }}),
  });
}

for (const file of current.keys()) {
  console.log(`Remove ${file}`);
  if (!apply) continue;
  await call(`${firestore}/${file}`, {method: "DELETE"});
  await call(`${storage}/storage/v1/b/${bucket}/o/${encodeURIComponent(`alertSounds/${file}`)}`, {method: "DELETE"});
}

console.log(apply ? "Done." : "Nothing was changed. Add --apply to publish.");
