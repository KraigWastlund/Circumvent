import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {isMessageType} from "../src/push";
import {
  isSystemMessageType,
  memberAddedMessageId,
  memberAddedText,
  memberAddition,
  memberLabel,
  phoneFor,
  recordedActor,
} from "../src/systemMessages";

const before = {isGroup: true, memberIds: ["kraig", "brenda"]};
const after = {isGroup: true, memberIds: ["kraig", "brenda", "logan"]};

describe("memberAddition", () => {
  it("finds the added member and the member who added them", () => {
    assert.deepEqual(memberAddition(before, after, "kraig"), {addedIds: ["logan"], actorId: "kraig"});
  });

  it("does not trust an actor who wasn't already a member", () => {
    for (const authId of ["logan", "owner@example.com", "", undefined, null, 7]) {
      assert.deepEqual(memberAddition(before, after, authId), {addedIds: ["logan"], actorId: null});
    }
  });

  it("ignores updates that add nobody", () => {
    assert.equal(memberAddition(before, {...before, memberIds: ["brenda", "kraig"]}, "kraig"), null);
    assert.equal(memberAddition(after, before, "logan"), null);
    assert.equal(memberAddition(before, undefined, "kraig"), null);
    assert.equal(memberAddition(undefined, after, "kraig"), null);
  });

  it("ignores 1:1 chats", () => {
    assert.equal(memberAddition(before, {...after, isGroup: false}, "kraig"), null);
  });

  it("detects someone who rejoins and reports several additions together", () => {
    assert.deepEqual(
      memberAddition({isGroup: true, memberIds: ["kraig"]}, after, "kraig")?.addedIds,
      ["brenda", "logan"],
    );
  });
});

describe("recordedActor", () => {
  const time = (ms: number) => ({ms, isEqual: (other: unknown) => (other as {ms?: number}).ms === ms});

  it("names the adder when the record belongs to this write", () => {
    const actor = recordedActor({actorId: "kraig", addedAt: time(5)}, time(5));
    assert.equal(actor, "kraig");
    assert.deepEqual(memberAddition(before, after, actor), {addedIds: ["logan"], actorId: "kraig"});
  });

  it("ignores missing, stale and malformed records", () => {
    assert.equal(recordedActor(undefined, time(5)), null);
    assert.equal(recordedActor({actorId: "kraig", addedAt: time(4)}, time(5)), null);
    assert.equal(recordedActor({actorId: "kraig", addedAt: time(5)}, undefined), null);
    assert.equal(recordedActor({actorId: "kraig", addedAt: null}, time(5)), null);
    assert.equal(recordedActor({actorId: 7, addedAt: time(5)}, time(5)), null);
  });
});

describe("member added copy", () => {
  it("names both people, or only the added one when the actor is unknown", () => {
    assert.equal(memberAddedText("Kraig", ["Logan"]), "Kraig added Logan");
    assert.equal(memberAddedText(null, ["Logan"]), "Logan was added");
    assert.equal(memberAddedText("Kraig", ["Logan", "Mia", "Bo"]), "Kraig added Logan, Mia and Bo");
    assert.equal(memberAddedText(null, ["Logan", "Mia"]), "Logan and Mia were added");
  });

  it("falls back from name to phone to Someone", () => {
    assert.equal(memberLabel(" Logan\n W ", "+15555550100"), "Logan W");
    assert.equal(memberLabel("  ", "+15555550100"), "+15555550100");
    assert.equal(memberLabel(undefined, undefined), "Someone");
    assert.equal(phoneFor({memberPhones: {logan: "+1555"}}, "logan"), "+1555");
    assert.equal(phoneFor({}, "logan"), undefined);
  });
});

describe("system message identity", () => {
  it("derives a stable, path-safe id from the event", () => {
    assert.equal(memberAddedMessageId("ab-1"), "memberAdded_ab-1");
    assert.equal(memberAddedMessageId("a/b.c"), "memberAdded_a_b_c");
  });

  it("is a system type, not a user message type", () => {
    assert.equal(isSystemMessageType("memberAdded"), true);
    assert.equal(isSystemMessageType("text"), false);
    assert.equal(isMessageType("memberAdded"), false);
  });
});
