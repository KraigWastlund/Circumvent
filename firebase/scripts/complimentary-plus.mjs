// Gives someone Yak Yak Plus for free, or takes it back (complimentaryPlus/{uid}, issue #137).
// The app picks up the change right away while it is open.
//
//   node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --phone +15555550100           (show)
//   node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --phone +15555550100 --grant
//   node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --phone +15555550100 --revoke
//   node firebase/scripts/complimentary-plus.mjs --project circumvent-ktw --list
//
// Use --uid <uid> instead of --phone for someone whose number you don't have.
// Signs in with `gcloud auth print-access-token`. With FIRESTORE_EMULATOR_HOST set it uses
// the emulator instead.
import {execFileSync} from "node:child_process";
import {parseArgs} from "node:util";

function fail(message) {
  console.error(message);
  process.exit(1);
}

const options = Object.fromEntries(["project", "phone", "uid"].map((name) => [name, {type: "string"}]));
for (const name of ["grant", "revoke", "list"]) options[name] = {type: "boolean", default: false};
const {values: args} = parseArgs({options});
const person = [args.phone, args.uid].filter(Boolean).length;
if (!args.project || (args.grant && args.revoke) || (args.list ? person || args.grant || args.revoke : person !== 1)) {
  fail("Usage: node complimentary-plus.mjs --project <id> (--phone <+number> | --uid <uid>) [--grant | --revoke]\n" +
    "       node complimentary-plus.mjs --project <id> --list");
}

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const root = `${emulator ? `http://${emulator}` : "https://firestore.googleapis.com"}/v1/` +
  `projects/${args.project}/databases/(default)/documents/`;
const token = emulator
  ? "owner"
  : execFileSync("gcloud", ["auth", "print-access-token"], {encoding: "utf8"}).trim();

/** null when the document doesn't exist. */
async function call(path, request = {}) {
  const response = await fetch(root + path, {
    ...request,
    headers: {
      "Authorization": `Bearer ${token}`,
      "Content-Type": "application/json",
      ...(emulator ? {} : {"x-goog-user-project": args.project}),
    },
  });
  if (response.status === 404) return null;
  if (!response.ok) fail(`${response.status} ${await response.text()}`);
  return response.json();
}

const document = (collection, id) => `${collection}/${encodeURIComponent(id)}`;

async function nameOf(uid) {
  const profile = await call(document("publicProfiles", uid));
  return profile?.fields?.displayName?.stringValue;
}

if (args.list) {
  let pageToken = "";
  let count = 0;
  do {
    const page = await call(`complimentaryPlus?pageSize=300&pageToken=${encodeURIComponent(pageToken)}`);
    for (const unlock of page?.documents ?? []) {
      if (unlock.fields?.active?.booleanValue !== true) continue;
      const uid = unlock.name.split("/").pop();
      console.log(`${uid}  ${await nameOf(uid) ?? "(no profile)"}`);
      count += 1;
    }
    pageToken = page?.nextPageToken ?? "";
  } while (pageToken);
  console.log(`${count} complimentary`);
} else {
  let uid = args.uid;
  if (args.phone) {
    const phone = args.phone.replace(/[\s().-]/g, "");
    if (!/^\+[1-9][0-9]{6,14}$/.test(phone)) fail("Write the number with + and the country code, like +15555550100.");
    uid = (await call(document("phoneNumbers", phone)))?.fields?.uid?.stringValue;
    if (!uid) fail("Nobody on Yak Yak has that number.");
  }
  const name = await nameOf(uid);
  if (!name) fail(`There is no profile for ${uid}.`);
  const path = document("complimentaryPlus", uid);
  if (args.grant) {
    await call(path, {
      method: "PATCH",
      body: JSON.stringify({
        fields: {active: {booleanValue: true}, grantedAt: {timestampValue: new Date().toISOString()}},
      }),
    });
  } else if (args.revoke) {
    await call(path, {method: "DELETE"});
  }
  const active = (await call(path))?.fields?.active?.booleanValue === true;
  console.log(`${name} (${uid}): complimentary Yak Yak Plus is ${active ? "ON" : "off"}`);
}
