// Runs the real shared list line functions against the Firestore emulator. See
// "npm run test:shared-list-lines" in the README.
import assert from "node:assert/strict";
import {createRequire} from "node:module";
import {beforeEach, it} from "node:test";

// Never let this reach a real project.
assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this through emulators:exec.");
assert.match(process.env.GCLOUD_PROJECT ?? "", /^demo-/, "Use a demo- project.");

const functionsRequire = createRequire(new URL("../functions/package.json", import.meta.url));
const {onSharedListWritten, onSharedListItemWritten} = functionsRequire("./lib/index.js");
const db = functionsRequire("firebase-admin/firestore").getFirestore();

const chat = db.doc("chats/family");
const list = chat.collection("lists").doc("l1");
const item = (id) => list.collection("items").doc(id);
const state = db.doc("sharedListLines/family_l1");
const start = Date.parse("2026-12-23T12:00:00Z");
const minutes = (count) => start + count * 60_000;

let eventCount = 0;

/** Makes a change and returns the event Firestore would send for it. */
async function write(ref, change, authId, at = start) {
  const before = await ref.get();
  await change(ref);
  const params = {chatId: "family", listId: "l1", ...(ref.path === list.path ? {} : {itemId: ref.id})};
  return {
    id: `e${eventCount += 1}`, time: new Date(at).toISOString(), authId, params,
    data: {before, after: await ref.get()},
  };
}
const deliver = (event) => (event.params.itemId ? onSharedListItemWritten : onSharedListWritten).run(event);
const change = async (...args) => deliver(await write(...args));

const createList = (ref) => ref.set({title: "Groceries", createdBy: "kraig", createdAt: new Date()});
const add = (text, uid) => (ref) => ref.set({text, addedBy: uid, createdAt: new Date(), done: false});
const check = (uid) => (ref) => ref.update({done: true, doneBy: uid, doneAt: new Date()});
const remove = (ref) => ref.delete();

const lines = async () => (await chat.collection("messages").orderBy("createdAt").get()).docs.map((doc) => doc.data());
const texts = async () => (await lines()).map((line) => line.text);

beforeEach(async () => {
  for (const collection of ["chats", "publicProfiles", "sharedListLines"]) {
    await db.recursiveDelete(db.collection(collection));
  }
  await chat.set({memberIds: ["kraig", "brenda"], isGroup: true, lastMessageText: "Hi"});
  await db.doc("publicProfiles/kraig").set({displayName: "Kraig"});
  await db.doc("publicProfiles/brenda").set({displayName: "Brenda"});
});

it("posts who created a list, and leaves the chat's preview alone", async () => {
  const before = (await chat.get()).data();
  await change(list, createList, "kraig");
  const [{createdAt, ...line}] = await lines();
  assert.deepEqual(line, {
    senderId: "system", type: "listChange", text: "Kraig created the list Groceries",
    listId: "l1", listTitle: "Groceries", actorId: "kraig",
  });
  assert.equal(createdAt.toMillis(), start);
  assert.deepEqual((await chat.get()).data(), before);
});

it("combines one person's quick changes and keeps others apart", async () => {
  await change(list, createList, "kraig");
  await change(item("milk"), add("Milk", "brenda"), "brenda", minutes(1));
  assert.deepEqual(await texts(), ["Kraig created the list Groceries", "Brenda added Milk to Groceries"]);

  await change(item("eggs"), add("Eggs", "brenda"), "brenda", minutes(2));
  await change(item("milk"), check("kraig"), "kraig", minutes(3));
  await change(item("eggs"), remove, "brenda", minutes(6));
  assert.deepEqual(await texts(), [
    "Kraig created the list Groceries", "Brenda updated Groceries", "Kraig checked off Milk on Groceries",
  ]);

  await change(item("milk"), remove, "brenda", minutes(20));
  assert.equal((await texts()).at(-1), "Brenda removed Milk from Groceries");
  assert.equal((await texts()).length, 4);
});

it("combines changes that arrive all at once", async () => {
  await createList(list);
  const events = [];
  for (let i = 0; i < 6; i += 1) {
    events.push(await write(item(`i${i}`), add(`Item ${i}`, "brenda"), "brenda", start + i * 1000));
  }
  await Promise.all(events.map(deliver));
  assert.deepEqual(await texts(), ["Brenda updated Groceries"]);
});

it("ignores redelivered events", async () => {
  const created = await write(list, createList, "kraig");
  const milk = await write(item("milk"), add("Milk", "brenda"), "brenda", minutes(1));
  for (const event of [created, milk, milk, created]) await deliver(event);
  assert.deepEqual(await texts(), ["Kraig created the list Groceries", "Brenda added Milk to Groceries"]);

  const eggs = await write(item("eggs"), add("Eggs", "brenda"), "brenda", minutes(2));
  await deliver(eggs);
  await deliver(eggs);
  assert.deepEqual((await state.get()).get("lines.brenda.eventIds"), [milk.id, eggs.id]);
});

it("posts one line for a deleted list, with nothing to open", async () => {
  await createList(list);
  await change(item("milk"), add("Milk", "kraig"), "kraig");
  const itemBefore = await item("milk").get();
  const listBefore = await list.get();
  await db.batch().delete(item("milk")).delete(list).commit();
  const base = {time: new Date(minutes(9)).toISOString(), authId: "brenda"};
  await onSharedListItemWritten.run({
    ...base, id: "gone1", params: {chatId: "family", listId: "l1", itemId: "milk"},
    data: {before: itemBefore, after: await item("milk").get()},
  });
  await onSharedListWritten.run({
    ...base, id: "gone2", params: {chatId: "family", listId: "l1"},
    data: {before: listBefore, after: await list.get()},
  });
  assert.deepEqual(await texts(), ["Kraig added Milk to Groceries", "Brenda deleted the list Groceries"]);
  assert.equal("listId" in (await lines())[1], false);
  assert.equal((await state.get()).exists, false);
});

it("doesn't name someone who isn't in the chat", async () => {
  await createList(list);
  await add("Milk", "kraig")(item("milk"));
  await change(item("milk"), remove, "owner@example.com");
  assert.deepEqual(await texts(), ["Someone removed Milk from Groceries"]);
});
