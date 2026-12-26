// Runs the real deleteMyAccount function against the emulators. Needs auth, functions,
// firestore and storage; see "npm run test:delete-account" in the README.
import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {after, before, it} from "node:test";
import {deleteApp, initializeApp} from "firebase/app";
import {connectAuthEmulator, getAuth, signInAnonymously} from "firebase/auth";
import {connectFunctionsEmulator, getFunctions, httpsCallable} from "firebase/functions";

// Never let this reach a real project.
for (const name of ["FIRESTORE_EMULATOR_HOST", "FIREBASE_AUTH_EMULATOR_HOST", "FIREBASE_STORAGE_EMULATOR_HOST"]) {
  assert.ok(process.env[name], `${name} is not set. Run this through emulators:exec.`);
}
const projectId = process.env.GCLOUD_PROJECT;
assert.match(projectId ?? "", /^demo-/, "Use a demo- project.");

const functionsRequire = createRequire(new URL("../functions/package.json", import.meta.url));
const admin = functionsRequire("firebase-admin/app").initializeApp({
  projectId, storageBucket: JSON.parse(process.env.FIREBASE_CONFIG ?? "{}").storageBucket ?? `${projectId}.appspot.com`,
});
const db = functionsRequire("firebase-admin/firestore").getFirestore(admin);
const adminAuth = functionsRequire("firebase-admin/auth").getAuth(admin);
const bucket = functionsRequire("firebase-admin/storage").getStorage(admin).bucket();

const PHONE = "+15555550100";
let app;
let auth;
let deleteMyAccount;

before(() => {
  app = initializeApp({projectId, apiKey: "demo"});
  auth = getAuth(app);
  connectAuthEmulator(auth, `http://${process.env.FIREBASE_AUTH_EMULATOR_HOST}`, {disableWarnings: true});
  const functions = getFunctions(app);
  connectFunctionsEmulator(functions, "127.0.0.1", 5001);
  deleteMyAccount = httpsCallable(functions, "deleteMyAccount");
});

after(async () => {
  await deleteApp(app);
});

it("deletes the caller everywhere, leaves everyone else alone, and can be repeated", async () => {
  await assert.rejects(deleteMyAccount(), {code: "functions/unauthenticated"});

  const {user} = await signInAnonymously(auth);
  const me = user.uid;
  const now = new Date();
  const exists = async (path) => (await db.doc(path).get()).exists;

  for (const [uid, phone] of [[me, PHONE], ["bob", "+15555550101"]]) {
    await db.doc(`users/${uid}`).set({uid, phoneNumber: phone, displayName: uid, fcmTokens: {d: "t"}});
    await db.doc(`publicProfiles/${uid}`).set({uid, displayName: uid});
    await db.doc(`phoneNumbers/${phone}`).set({uid, displayName: uid});
    await db.doc(`users/${uid}/events/e1`).set({kind: "birthday", title: "Grandma", createdBy: uid});
    await db.doc(`users/${uid}/bookmarks/m1`).set({chatId: "group", createdAt: now});
    await db.doc(`users/${uid}/settings/chatList`).set({pinnedChatIds: ["group"], pinnedColumns: 3});
    await bucket.file(`profilePhotos/${uid}/a.jpg`).save("x", {contentType: "image/jpeg"});
    await db.doc(`alertSoundSettings/${uid}`).set({defaultSound: "custom-a.caf"});
    await db.doc(`complimentaryPlus/${uid}`).set({active: true});
    await bucket.file(`customAlertSounds/${uid}/custom-a.caf`).save("x", {contentType: "audio/x-caf"});
  }
  const members = {memberIds: [me, "bob"], memberPhones: {[me]: PHONE, bob: "+15555550101"}, updatedAt: now};
  await db.doc("chats/dm").set({...members, isGroup: false, typingAt: {[me]: now}, memberDisplayNames: {[me]: "Boss", bob: "Bob"}});
  await db.doc("chats/leftGroup").set({
    memberIds: ["bob"], isGroup: true, memberDisplayNames: {[me]: "Boss", bob: "Bob"}, updatedAt: now,
  });
  await db.doc("chats/group").set({
    ...members, isGroup: true, createdBy: me,
    typingAt: {[me]: now}, lastReadAt: {[me]: now, bob: now}, mutedBy: {[me]: true, bob: true},
    markedUnreadAt: {[me]: now, bob: now},
    hiddenAt: {[me]: now, bob: now},
    memberDisplayNames: {[me]: "Boss"},
  });
  for (const uid of [me, "bob"]) {
    await db.doc(`chats/other/invites/${uid}`).set({chatId: "other", uid, invitedBy: "cara", createdAt: now});
    await db.doc(`chats/other/joinRequests/${uid}`).set({chatId: "other", uid, createdAt: now});
    await db.doc(`blocks/${uid}`).set({uids: ["cara"], updatedAt: now});
  }
  for (const uid of [me, "bob"]) {
    await db.doc(`chats/group/typing/${uid}`).set({updatedAt: now});
    await db.doc(`chats/dm/typing/${uid}`).set({updatedAt: now});
  }
  await db.doc("chats/group/messages/m1").set({senderId: me, type: "text", text: "Hi"});
  await db.doc(`gameRateLimits/${me}`).set({windowStartMs: 0, count: 1});
  // In a group they left before.
  await db.doc("chats/left/games/g1").set({status: "finished", playerIds: [me, "bob"], playedIds: [me, "bob"]});
  await db.doc("chats/left/games/g1/results/current").set({questions: [], scores: {[me]: 9, bob: 4}});
  await db.doc("gameSecrets/left_g1").set({questions: [], picks: {[me]: [0], bob: [1]}});

  // On their profile and shared with the 1:1 chat, which they stay a member of.
  await db.doc(`users/${me}/events/mine`).set({
    kind: "birthday", title: me, date: "06-10", timeZone: "UTC", reminder: "day", createdBy: me, sharedWith: ["dm"],
  });
  const copy = `chats/dm/events/profile_${me}_mine`;
  const waitFor = async (expected) => {
    for (let tries = 0; tries < 100 && await exists(copy) !== expected; tries += 1) {
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
    assert.equal(await exists(copy), expected, copy);
  };
  await waitFor(true);

  assert.deepEqual((await deleteMyAccount()).data, {deleted: true});
  await waitFor(false);

  for (const path of [`users/${me}`, `users/${me}/events/e1`, `users/${me}/bookmarks/m1`, `users/${me}/settings/chatList`, `publicProfiles/${me}`, `phoneNumbers/${PHONE}`,
    `alertSoundSettings/${me}`, `complimentaryPlus/${me}`]) {
    assert.equal(await exists(path), false, path);
  }
  assert.equal(await exists(`deletedAccounts/${me}`), true);
  assert.deepEqual((await bucket.getFiles({prefix: "profilePhotos/"}))[0].map((f) => f.name), ["profilePhotos/bob/a.jpg"]);
  assert.deepEqual((await bucket.getFiles({prefix: "customAlertSounds/"}))[0].map((f) => f.name),
    ["customAlertSounds/bob/custom-a.caf"]);
  await assert.rejects(adminAuth.getUser(me), {code: "auth/user-not-found"});

  for (const collection of ["chats/other/invites", "chats/other/joinRequests", "chats/group/typing", "chats/dm/typing", "blocks"]) {
    assert.equal(await exists(`${collection}/${me}`), false, collection);
    assert.equal(await exists(`${collection}/bob`), true, collection);
  }

  assert.equal(await exists(`gameRateLimits/${me}`), false);
  const inGame = async (path) => (await db.doc(path).get()).data();
  assert.deepEqual(await inGame("chats/left/games/g1"), {status: "finished", playerIds: ["bob"], playedIds: ["bob"]});
  assert.deepEqual((await inGame("chats/left/games/g1/results/current")).scores, {bob: 4});
  assert.deepEqual((await inGame("gameSecrets/left_g1")).picks, {bob: [1]});

  const group = (await db.doc("chats/group").get()).data();
  assert.deepEqual(group.memberIds, ["bob"]);
  assert.deepEqual(group.memberPhones, {bob: "+15555550101"});
  assert.deepEqual(group.typingAt, {});
  assert.deepEqual(Object.keys(group.lastReadAt), ["bob"]);
  assert.deepEqual(group.mutedBy, {bob: true});
  assert.deepEqual(Object.keys(group.markedUnreadAt), ["bob"]);
  assert.deepEqual(Object.keys(group.hiddenAt), ["bob"]);
  assert.equal(group.updatedAt.toMillis(), now.getTime());
  const dm = (await db.doc("chats/dm").get()).data();
  assert.deepEqual(dm.memberIds, [me, "bob"]);
  assert.deepEqual(dm.memberPhones, {[me]: "Deleted account", bob: "+15555550101"});
  assert.deepEqual(group.memberDisplayNames, {});
  for (const path of ["chats/dm", "chats/leftGroup"]) {
    assert.deepEqual((await db.doc(path).get()).data().memberDisplayNames, {bob: "Bob"}, path);
  }
  assert.equal(await exists("chats/group/messages/m1"), true);
  for (const path of ["users/bob", "users/bob/events/e1", "users/bob/bookmarks/m1", "users/bob/settings/chatList", "publicProfiles/bob", "phoneNumbers/+15555550101",
    "alertSoundSettings/bob", "complimentaryPlus/bob"]) {
    assert.equal(await exists(path), true, path);
  }

  // The app may never hear back from a call that worked, so it must be able to repeat it.
  assert.deepEqual((await deleteMyAccount()).data, {deleted: true});
});
