// Runs the real profile event code against the Firestore emulator. See
// "npm run test:profile-events" in the README.
import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {beforeEach, it} from "node:test";

// Never let this reach a real project.
assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this through emulators:exec.");
assert.match(process.env.GCLOUD_PROJECT ?? "", /^demo-/, "Use a demo- project.");

const functionsRequire = createRequire(new URL("../functions/package.json", import.meta.url));
const {onProfileEventWritten, onChatMemberAdded} = functionsRequire("./lib/index.js");
const db = functionsRequire("firebase-admin/firestore").getFirestore();

const original = db.doc("users/ann/events/b");
const copy = (chatId) => db.doc(`chats/${chatId}/events/profile_ann_b`);
const birthday = {
  kind: "birthday", title: "Ann", date: "06-10", timeZone: "UTC", reminder: "day",
  createdBy: "ann", createdAt: new Date(0), updatedAt: new Date(0), remindAt: new Date(),
};

/** Makes a change to a document and runs the function on it, as Firestore does. */
async function change(ref, fn, params, write) {
  const before = await ref.get();
  await write();
  await fn.run({params, data: {before, after: await ref.get()}});
}
const changeOriginal = (write) => change(original, onProfileEventWritten, {uid: "ann", eventId: "b"}, write);
const sharedIn = async (...ids) => (await Promise.all(ids.map(async (id) => (await copy(id).get()).exists)));

beforeEach(async () => {
  for (const collection of ["users", "chats", "blocks"]) {
    await db.recursiveDelete(db.collection(collection));
  }
  await db.doc("chats/family").set({memberIds: ["ann", "ben"], isGroup: true});
  await db.doc("chats/friends").set({memberIds: ["ann", "cat"], isGroup: true});
  await db.doc("chats/ann_ben").set({memberIds: ["ann", "ben"], isGroup: false});
  await db.doc("chats/others").set({memberIds: ["ben"], isGroup: true});
});

it("shows an entry only in the chosen chats, and follows every change", async () => {
  await changeOriginal(() => original.set({...birthday, sharedWith: []}));
  assert.deepEqual(await sharedIn("family", "friends", "ann_ben"), [false, false, false]);

  await changeOriginal(() => original.update({sharedWith: ["family", "ann_ben"]}));
  assert.deepEqual(await sharedIn("family", "friends", "ann_ben"), [true, false, true]);
  const data = (await copy("family").get()).data();
  assert.equal(data.profileOwner, "ann");
  // Would tell members about the other chats, and remind them twice.
  assert.equal("sharedWith" in data, false);
  assert.equal("remindAt" in data, false);

  await changeOriginal(() => original.update({date: "06-11", sharedWith: ["family", "friends"]}));
  assert.deepEqual(await sharedIn("family", "friends", "ann_ben"), [true, true, false]);
  assert.equal((await copy("family").get()).get("date"), "06-11");

  await changeOriginal(() => original.delete());
  assert.deepEqual(await sharedIn("family", "friends"), [false, false]);
});

it("doesn't share with a chat its owner isn't in, or a blocked 1:1 chat", async () => {
  await db.doc("blocks/ben").set({uids: ["ann"]});
  await changeOriginal(() => original.set({...birthday, sharedWith: ["others", "ann_ben", "missing", "a/b", "family"]}));
  assert.deepEqual(await sharedIn("others", "ann_ben", "missing", "family"), [false, false, false, true]);
  const left = (await original.get()).get("sharedWith");
  assert.equal(left.includes("others") || left.includes("ann_ben") || left.includes("missing"), false);
});

it("uses the original as it is now when changes arrive late", async () => {
  await original.set({...birthday, sharedWith: ["family"]});
  const old = await original.get();
  await changeOriginal(() => original.update({sharedWith: []}));
  const none = await db.doc("users/ann/events/none").get();
  await onProfileEventWritten.run({params: {uid: "ann", eventId: "b"}, data: {before: none, after: old}});
  assert.deepEqual(await sharedIn("family"), [false]);
});

it("stops sharing with a chat its owner leaves", async () => {
  await changeOriginal(() => original.set({...birthday, sharedWith: ["family", "friends"]}));
  const chat = db.doc("chats/family");
  await changeOriginal(() => change(chat, onChatMemberAdded, {chatId: "family"}, () => chat.update({memberIds: ["ben"]})));
  assert.deepEqual((await original.get()).get("sharedWith"), ["friends"]);
  assert.deepEqual(await sharedIn("family", "friends"), [false, true]);
});

it("leaves manual events alone", async () => {
  await copy("family").set({...birthday, title: "Manual"});
  await changeOriginal(() => original.set({...birthday, sharedWith: ["friends"]}));
  await changeOriginal(() => original.delete());
  assert.deepEqual(await sharedIn("family", "friends"), [true, false]);
});
