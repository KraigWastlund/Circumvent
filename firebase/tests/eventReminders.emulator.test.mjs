// Runs the real sendEventReminders function against the Firestore emulator, with sending
// replaced. See "npm run test:event-reminders" in the README.
import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {it} from "node:test";

// Never let this reach a real project.
assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this through emulators:exec.");
assert.match(process.env.GCLOUD_PROJECT ?? "", /^demo-/, "Use a demo- project.");

const functionsRequire = createRequire(new URL("../functions/package.json", import.meta.url));
const {sendEventReminders} = functionsRequire("./lib/index.js");
const db = functionsRequire("firebase-admin/firestore").getFirestore();
const sent = [];
functionsRequire("firebase-admin/messaging").getMessaging().sendEach = async (messages) => {
  sent.push(...messages);
  return {successCount: messages.length, failureCount: 0, responses: messages.map(() => ({success: true}))};
};

it("reminds the right people once, and sets up the next birthday", async () => {
  const now = Date.now();
  const due = new Date(now - 60_000);
  const later = new Date(now + 3_600_000);
  const tomorrow = new Date(now + 24 * 3_600_000).toISOString().slice(0, 10);
  const birthday = {kind: "birthday", title: "Grandma", date: tomorrow.slice(5), timeZone: "UTC", reminder: "day"};
  const party = {...birthday, kind: "event", title: "Party", date: tomorrow};

  for (const uid of ["ann", "ben", "cat"]) {
    await db.doc(`users/${uid}`).set({fcmTokens: {d: `token-${uid}`}});
  }
  const members = {memberIds: ["ann", "ben", "cat"], isGroup: true, mutedBy: {cat: true}};
  await db.doc("chats/family").set(members);
  await db.doc("chats/ann_ben").set({memberIds: ["ann", "ben"], isGroup: false});
  await db.doc("blocks/ann").set({uids: ["ben"]});
  await db.doc("chats/family/events/birthday").set({...birthday, remindAt: due});
  await db.doc("chats/family/events/later").set({...party, remindAt: later});
  await db.doc("chats/family/events/broken").set({kind: "event", remindAt: due});
  await db.doc("chats/ann_ben/events/blocked").set({...party, remindAt: due});
  await db.doc("users/cat/events/own").set({...party, title: "Dentist", remindAt: due});

  await sendEventReminders.run({scheduleTime: new Date().toISOString()});
  await sendEventReminders.run({scheduleTime: new Date().toISOString()});

  const summary = sent.map(({token, notification, data}) => [token, notification.title, notification.body, data.chatId]);
  assert.deepEqual(summary.sort(), [
    ["token-ann", "Grandma's birthday", "Tomorrow", "family"],
    ["token-ben", "Grandma's birthday", "Tomorrow", "family"],
    ["token-cat", "Dentist", "Tomorrow", undefined],
  ]);

  const remindAt = async (path) => (await db.doc(path).get()).get("remindAt")?.toMillis();
  assert.ok(await remindAt("chats/family/events/birthday") > now + 300 * 24 * 3_600_000);
  assert.equal(await remindAt("chats/family/events/later"), later.getTime());
  for (const path of ["chats/family/events/broken", "chats/ann_ben/events/blocked", "users/cat/events/own"]) {
    assert.equal(await remindAt(path), undefined, path);
  }
});

it("reminds about a profile entry once each, only through chats its owner is in", async () => {
  sent.length = 0;
  const now = Date.now();
  const tomorrow = new Date(now + 24 * 3_600_000).toISOString().slice(0, 10);
  for (const uid of ["own", "both", "muted", "stranger"]) {
    await db.doc(`users/${uid}`).set({fcmTokens: {d: `token-${uid}`}});
  }
  await db.doc("chats/p1").set({memberIds: ["own", "both", "muted"], isGroup: true, mutedBy: {muted: true, own: true}});
  await db.doc("chats/p2").set({memberIds: ["own", "both"], isGroup: true});
  await db.doc("chats/left").set({memberIds: ["stranger"], isGroup: true});
  await db.doc("users/own/events/b").set({
    kind: "birthday", title: "Olive", date: tomorrow.slice(5), timeZone: "UTC", reminder: "day",
    sharedWith: ["p1", "p2", "left"], remindAt: new Date(now - 60_000),
  });
  await sendEventReminders.run({scheduleTime: new Date().toISOString()});
  assert.deepEqual(sent.map(({token, notification, data}) => [token, notification.title, data.chatId]).sort(), [
    ["token-both", "Olive's birthday", "p1"],
    ["token-own", "Olive's birthday", undefined],
  ]);
});
