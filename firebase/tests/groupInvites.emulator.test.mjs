// Runs the built group invite functions and the phone number cleanup script against the
// Firestore emulator (npm run test:group-invites inside emulators:exec --only firestore).
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createRequire} from "node:module";
import {beforeEach, describe, it} from "node:test";
import {fileURLToPath} from "node:url";

assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this inside the Firestore emulator.");
const project = process.env.GCLOUD_PROJECT ?? "demo-circumvent";
process.env.GCLOUD_PROJECT = project;

const require = createRequire(new URL("../functions/package.json", import.meta.url));
const functions = require("./lib/index.js");
const {getFirestore} = require("firebase-admin/firestore");
const db = getFirestore();

const call = (name, uid, data) => functions[name].run({auth: {uid}, data});
const chat = async (id) => (await db.doc(`chats/${id}`).get()).data();
const invites = async (id) => (await db.collection(`chats/${id}/invites`).get()).docs.map((d) => d.id).sort();

beforeEach(async () => {
  await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${project}/databases/(default)/documents`,
    {method: "DELETE"},
  );
  for (const [index, uid] of ["alice", "bob", "cara"].entries()) {
    await db.doc(`users/${uid}`).set({uid, displayName: uid, phoneNumber: `+1555555010${index}`});
  }
});

describe("group invites", () => {
  it("goes from creating a group to joining and declining", async () => {
    const {chatId} = await call("createGroup", "alice", {title: "Family", uids: ["bob"]});
    const created = await chat(chatId);
    assert.deepEqual(created.memberIds, ["alice"]);
    assert.equal(created.memberPhones, undefined);
    assert.ok(created.createdAt.isEqual(created.updatedAt));

    // The add call in builds up to 15.
    await call("addGroupMemberByUid", "alice", {chatId, uid: "cara"});
    assert.deepEqual(await invites(chatId), ["bob", "cara"]);
    assert.deepEqual((await chat(chatId)).memberIds, ["alice"]);

    assert.deepEqual(await call("respondToGroupInvite", "bob", {chatId, accept: true}), {joined: true});
    assert.deepEqual(await call("respondToGroupInvite", "cara", {chatId, accept: false}), {joined: false});
    const joined = await chat(chatId);
    assert.deepEqual(joined.memberIds, ["alice", "bob"]);
    assert.ok(!JSON.stringify(joined).includes("+1555"));
    assert.deepEqual(await invites(chatId), []);

    const adder = (await db.doc(`memberAdders/${chatId}_bob`).get()).data();
    assert.equal(adder.actorId, "alice");
    assert.ok(adder.addedAt.isEqual(joined.updatedAt));

    // Declining doesn't stop a new invite.
    await call("inviteToGroup", "bob", {chatId, uids: ["cara"]});
    const invite = (await db.doc(`chats/${chatId}/invites/cara`).get()).data();
    assert.deepEqual(
      {...invite, createdAt: null},
      {chatId, uid: "cara", invitedBy: "bob", inviterName: "bob", title: "Family", createdAt: null},
    );
  });
});

describe("clear-member-phones.mjs", () => {
  const run = (...extra) => execFileSync(
    process.execPath,
    [fileURLToPath(new URL("../scripts/clear-member-phones.mjs", import.meta.url)), "--project", project, ...extra],
    {encoding: "utf8"},
  );

  it("removes stored numbers and nothing else", async () => {
    const base = {isGroup: true, title: "Family", updatedAt: new Date(5), mutedBy: {bob: true}};
    await db.doc("chats/g").set({...base, memberIds: ["alice", "bob"], memberPhones: {alice: "+15555550100", bob: "+15555550101"}});
    await db.doc("chats/d").set({...base, memberIds: ["alice", "x"], memberPhones: {alice: "+15555550100", x: "Deleted account"}});
    await db.doc("chats/n").set({...base, memberIds: ["alice"]});
    const before = await chat("g");

    assert.match(run(), /3 chats, 2 with stored memberPhones, 0 cleared/);
    assert.deepEqual(await chat("g"), before);

    assert.match(run("--apply"), /2 cleared, 0 failed/);
    const {memberPhones, ...rest} = before;
    assert.deepEqual(await chat("g"), rest);
    assert.deepEqual((await chat("d")).memberPhones, {x: "Deleted account"});
    assert.match(run("--apply"), /0 with stored memberPhones, 0 cleared/);
  });
});
