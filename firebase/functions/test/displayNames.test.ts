import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {nameInChat, profileChatName} from "../src/displayNames";

describe("display names", () => {
  it("reads a person's own name in the chat", () => {
    const chat = {memberDisplayNames: {bob: " Dad ", cara: "  ", dan: 7}};
    assert.equal(nameInChat("bob", chat), "Dad");
    for (const uid of ["cara", "dan", "erin", "constructor"]) {
      assert.equal(nameInChat(uid, chat), "", uid);
    }
    assert.equal(nameInChat("bob", {}), "");
    assert.equal(nameInChat("bob", {memberDisplayNames: null}), "");
    assert.equal(nameInChat("bob", undefined), "");
  });

  it("prefers the profile's Display Name over the profile name", () => {
    assert.equal(profileChatName({displayName: "Robert", chatDisplayName: " Bob "}), "Bob");
    assert.equal(profileChatName({displayName: " Robert ", chatDisplayName: " "}), "Robert");
    assert.equal(profileChatName({displayName: "Robert"}), "Robert");
    assert.equal(profileChatName(undefined), "");
  });
});
