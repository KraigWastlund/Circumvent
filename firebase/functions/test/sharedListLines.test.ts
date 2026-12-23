import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {
  COMBINE_WINDOW_MS,
  combinedText,
  itemChange,
  joinsLine,
  listChange,
  listChangeText,
} from "../src/sharedListLines";

const milk = {text: "Milk", addedBy: "brenda", done: false};
const checked = {...milk, done: true, doneBy: "logan"};

describe("listChange", () => {
  it("tells created, renamed and deleted apart", () => {
    const list = {title: "Groceries", createdBy: "kraig"};
    assert.deepEqual(listChange(undefined, list), {kind: "created", actorId: "kraig"});
    assert.deepEqual(listChange(list, undefined), {kind: "deleted"});
    assert.deepEqual(listChange(list, {...list, title: "Food"}), {kind: "renamed", subject: "Groceries"});
    assert.equal(listChange(list, {...list}), null);
    assert.equal(listChange(undefined, undefined), null);
  });
});

describe("itemChange", () => {
  it("says what happened, and who did it when the item does", () => {
    assert.deepEqual(itemChange(undefined, milk), {kind: "added", subject: "Milk", actorId: "brenda"});
    assert.deepEqual(itemChange(milk, checked), {kind: "checked", subject: "Milk", actorId: "logan"});
    // Not whoever added or checked it: anyone can uncheck and remove.
    assert.deepEqual(itemChange(checked, milk), {kind: "unchecked", subject: "Milk"});
    assert.deepEqual(itemChange(checked, undefined), {kind: "removed", subject: "Milk"});
  });

  it("ignores someone checking off what already was", () => {
    assert.equal(itemChange(checked, {...checked, doneBy: "kraig"}), null);
  });
});

describe("listChangeText", () => {
  it("words every change", () => {
    const say = (kind: Parameters<typeof listChangeText>[1]["kind"], subject = "Milk") => (
      listChangeText("Brenda", {kind, subject}, "Groceries")
    );
    assert.equal(say("created"), "Brenda created the list Groceries");
    assert.equal(say("deleted"), "Brenda deleted the list Groceries");
    assert.equal(say("renamed", "Food"), "Brenda renamed the list Food to Groceries");
    assert.equal(say("added"), "Brenda added Milk to Groceries");
    assert.equal(say("checked"), "Brenda checked off Milk on Groceries");
    assert.equal(say("unchecked"), "Brenda unchecked Milk on Groceries");
    assert.equal(say("removed"), "Brenda removed Milk from Groceries");
    assert.equal(combinedText("Brenda", "Groceries"), "Brenda updated Groceries");
  });

  it("shortens long items without cutting an emoji in half", () => {
    const line = listChangeText("Brenda", {kind: "added", subject: "🥛".repeat(500)}, "Groceries");
    assert.equal(line, `Brenda added ${"🥛".repeat(60)}… to Groceries`);
  });
});

describe("joinsLine", () => {
  it("joins changes close to the line's others, in either order", () => {
    const line = {messageId: "m", firstAtMs: 1e9, lastAtMs: 1e9 + 1000, eventIds: []};
    assert.equal(joinsLine(line, line.lastAtMs + COMBINE_WINDOW_MS), true);
    assert.equal(joinsLine(line, line.lastAtMs + COMBINE_WINDOW_MS + 1), false);
    assert.equal(joinsLine(line, line.firstAtMs - 500), true);
    assert.equal(joinsLine(line, line.firstAtMs - COMBINE_WINDOW_MS - 1), false);
  });
});
