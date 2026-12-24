// Runs the built message encryption functions and script against the Firestore emulator
// (npm run test:message-encryption inside emulators:exec --only firestore).
import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import {createRequire} from "node:module";
import {beforeEach, describe, it} from "node:test";
import {fileURLToPath} from "node:url";

assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this inside the Firestore emulator.");
const project = process.env.GCLOUD_PROJECT ?? "demo-circumvent";
process.env.GCLOUD_PROJECT = project;
process.env.MESSAGE_KEY = Buffer.alloc(32, 7).toString("base64");

const require = createRequire(new URL("../functions/package.json", import.meta.url));
const functions = require("./lib/index.js");
const {isSealed, unseal} = require("./lib/messageCrypto.js");
const {getFirestore, Timestamp} = require("firebase-admin/firestore");
const db = getFirestore();

const script = (...extra) => execFileSync(
  process.execPath,
  [fileURLToPath(new URL("../scripts/message-encryption.mjs", import.meta.url)), ...extra, "--project", project],
  {encoding: "utf8", stdio: ["ignore", "pipe", "pipe"]},
);
const read = async (path) => (await db.doc(path).get()).data();
const keys = (uid) => functions.getChatKeys.run({auth: {uid}, data: null});
const at = Timestamp.fromMillis(1_700_000_000_000);

async function written(path) {
  const [, chatId, , messageId] = path.split("/");
  await functions.onMessageWritten.run({
    params: {chatId, messageId},
    data: {after: await db.doc(path).get()},
  });
}

beforeEach(async () => {
  await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${project}/databases/(default)/documents`,
    {method: "DELETE"},
  );
  await db.doc("chats/c1").set({
    memberIds: ["ann", "bob"], isGroup: true, lastMessageText: "Dinner?", lastMessageSenderId: "ann", updatedAt: at,
  });
  await db.doc("chats/c2").set({memberIds: ["bob"], isGroup: true, updatedAt: at});
  await db.doc("chats/c1/messages/m1").set({senderId: "ann", type: "text", text: "Dinner?", createdAt: at});
  await db.doc("chats/c1/messages/poll").set({
    senderId: "ann", type: "text", text: "Poll: Where?", poll: {question: "Where?", options: ["Home", "Out"]}, createdAt: at,
  });
  await db.doc("chats/c1/messages/gif").set({senderId: "ann", type: "text", text: "GIF", gif: {url: "x"}, createdAt: at});
  await db.doc("chats/c1/messages/added").set({senderId: "system", type: "memberAdded", text: "A added B", createdAt: at});
});

describe("message encryption", () => {
  it("leaves plain text alone until it's turned on", async () => {
    await written("chats/c1/messages/m1");
    assert.equal((await read("chats/c1/messages/m1")).text, "Dinner?");
    assert.equal((await keys("ann")).encrypt, false);
    assert.throws(() => script("migrate", "--apply"));
  });

  it("encrypts what an app wrote as plain text", async () => {
    script("enable");
    await written("chats/c1/messages/m1");
    const {keys: annKeys, encrypt} = await keys("ann");
    assert.equal(encrypt, true);
    assert.deepEqual(Object.keys(annKeys), ["c1"]);
    const key = Buffer.from(annKeys.c1, "base64");
    const message = await read("chats/c1/messages/m1");
    const chat = await read("chats/c1");
    assert.equal(unseal(message.text, key), "Dinner?");
    assert.equal(unseal(chat.lastMessageText, key), "Dinner?");
    // The chat keeps its place in everyone's list.
    assert.ok(chat.updatedAt.isEqual(at));

    await written("chats/c1/messages/m1");
    assert.equal((await read("chats/c1/messages/m1")).text, message.text);
  });

  it("encrypts everything already stored, once, and still shows reports", async () => {
    const report = await functions.reportUser.run({
      auth: {uid: "bob"}, data: {chatId: "c1", uid: "ann", messageId: "m1", reason: "spam"},
    });
    script("enable");
    assert.match(script("status"), /4 messages read\. 4 messages, previews and reports with plain text, 0 encrypted/);
    assert.match(script("migrate", "--apply"), /4 encrypted, 0 failed/);
    assert.match(script("migrate", "--apply"), /0 messages, previews and reports with plain text/);

    const key = Buffer.from((await keys("bob")).keys.c1, "base64");
    const poll = await read("chats/c1/messages/poll");
    assert.deepEqual(poll.poll.options.map((option) => unseal(option, key)), ["Home", "Out"]);
    assert.ok(poll.createdAt.isEqual(at));
    assert.equal((await read("chats/c1/messages/gif")).text, "GIF");
    assert.equal((await read("chats/c1/messages/added")).text, "A added B");

    const stored = await read(`reports/${report.reportId}`);
    assert.ok(isSealed(stored.message.text));
    assert.equal(stored.message.senderId, "ann");
    assert.match(script("reports"), /"text": "Dinner\?"/);
  });

  it("encrypts the copy in a new report", async () => {
    script("enable");
    const {reportId} = await functions.reportUser.run({
      auth: {uid: "bob"}, data: {chatId: "c1", uid: "ann", messageId: "m1", reason: "spam"},
    });
    assert.ok(isSealed((await read(`reports/${reportId}`)).message.text));
  });
});
