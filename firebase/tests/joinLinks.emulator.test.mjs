// Runs the built join link functions against the Firestore emulator
// (npm run test:join-links inside emulators:exec --only firestore).
import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {beforeEach, it} from "node:test";

assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this inside the Firestore emulator.");
const project = process.env.GCLOUD_PROJECT ?? "demo-circumvent";
process.env.GCLOUD_PROJECT = project;

const require = createRequire(new URL("../functions/package.json", import.meta.url));
const functions = require("./lib/index.js");
const {getFirestore} = require("firebase-admin/firestore");
const db = getFirestore();

const call = (name, uid, data) => functions[name].run({auth: {uid}, data});
const data = async (path) => (await db.doc(path).get()).data();

beforeEach(async () => {
  await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${project}/databases/(default)/documents`,
    {method: "DELETE"},
  );
  for (const uid of ["alice", "bob", "cara"]) {
    // No push tokens, so nothing is sent.
    await db.doc(`users/${uid}`).set({uid, displayName: uid, phoneNumber: "+15555550100"});
  }
  await db.doc("chats/g").set({isGroup: true, title: "Family", memberIds: ["alice"], createdBy: "alice"});
});

it("goes from a link to asking, approving and turning it off", async () => {
  const {code} = await call("setJoinLink", "alice", {chatId: "g", enabled: true});
  assert.equal((await data("chats/g/joinLink/current")).code, code);
  assert.equal((await data(`joinLinks/${code}`)).chatId, "g");

  assert.deepEqual(await call("openJoinLink", "bob", {code}), {status: "open", title: "Family"});
  for (const uid of ["bob", "cara"]) {
    assert.deepEqual(await call("requestToJoin", uid, {code}), {status: "requested", title: "Family"});
  }
  const request = await data("chats/g/joinRequests/bob");
  assert.deepEqual(Object.keys(request).sort(), ["chatId", "createdAt", "uid"]);
  assert.deepEqual((await data("chats/g")).memberIds, ["alice"]);

  assert.deepEqual(await call("answerJoinRequest", "alice", {chatId: "g", uid: "bob", accept: true}), {joined: true});
  const chat = await data("chats/g");
  assert.deepEqual(chat.memberIds, ["alice", "bob"]);
  assert.ok(!JSON.stringify(chat).includes("+1555"));
  // What the "alice added bob" thread line is made from.
  const adder = await data("memberAdders/g_bob");
  assert.equal(adder.actorId, "alice");
  assert.ok(adder.addedAt.isEqual(chat.updatedAt));

  assert.deepEqual(await call("answerJoinRequest", "bob", {chatId: "g", uid: "cara", accept: false}), {joined: false});
  assert.ok((await db.collection("chats/g/joinRequests").get()).empty);

  assert.deepEqual(await call("setJoinLink", "bob", {chatId: "g", enabled: false}), {code: null});
  assert.equal(await data("chats/g/joinLink/current"), undefined);
  assert.equal(await data(`joinLinks/${code}`), undefined);
  await assert.rejects(call("requestToJoin", "cara", {code}), {code: "not-found"});
});
