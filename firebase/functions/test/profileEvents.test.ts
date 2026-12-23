import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {affectsCopies, MAX_SHARED_CHATS, removedMemberIds, sharedChatIds} from "../src/profileEvents";

describe("profile events", () => {
  const entry = {kind: "birthday", title: "Ann", date: "06-10", timeZone: "UTC", reminder: "day", sharedWith: ["a"]};

  it("reads only usable chat ids, once each", () => {
    assert.deepEqual(sharedChatIds(undefined), []);
    assert.deepEqual(sharedChatIds({sharedWith: "a"}), []);
    assert.deepEqual(sharedChatIds({sharedWith: ["a", "a", 1, "", "x/y", "..", "b"]}), ["a", "b"]);
    assert.equal(sharedChatIds({sharedWith: Array.from({length: 200}, (_, i) => `c${i}`)}).length, MAX_SHARED_CHATS);
  });

  it("ignores private events and a moved reminder", () => {
    assert.equal(affectsCopies(entry, {...entry, remindAt: 5}), false);
    assert.equal(affectsCopies(undefined, {...entry, sharedWith: []}), false);
    assert.equal(affectsCopies(undefined, entry), true);
    assert.equal(affectsCopies(entry, undefined), true);
    assert.equal(affectsCopies(entry, {...entry, sharedWith: []}), true);
    assert.equal(affectsCopies(entry, {...entry, date: "06-11"}), true);
  });

  it("finds who left a chat", () => {
    assert.deepEqual(removedMemberIds({memberIds: ["a", "b"]}, {memberIds: ["b", "c"]}), ["a"]);
    assert.deepEqual(removedMemberIds(undefined, {memberIds: ["b"]}), []);
    assert.deepEqual(removedMemberIds({memberIds: ["a"]}, undefined), []);
  });
});
