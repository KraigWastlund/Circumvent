import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {
  isMessageType,
  isTapback,
  notificationBody,
  notificationTitle,
  recipientIds,
  stringList,
  tapbackEmoji,
  tokenList,
} from "../src/push";

describe("recipientIds", () => {
  it("excludes the sender and drops invalid member ids", () => {
    assert.deepEqual(
      recipientIds(["alice", "bob", "alice", 12, "", "cara"], "alice"),
      ["bob", "cara"],
    );
  });

  it("returns an empty list when the chat payload is incomplete", () => {
    assert.deepEqual(recipientIds(undefined, "alice"), []);
    assert.deepEqual(recipientIds(["bob"], ""), []);
  });
});

describe("notificationBody", () => {
  it("summarizes media messages", () => {
    assert.equal(notificationBody({type: "image"}), "Sent a photo");
    assert.equal(notificationBody({type: "video"}), "Sent a video");
  });

  it("uses trimmed text and truncates long previews", () => {
    assert.equal(notificationBody({type: "text", text: "  hello  "}), "hello");
    const longText = "a".repeat(130);
    assert.equal(notificationBody({type: "text", text: longText}), `${"a".repeat(117)}...`);
  });
});

describe("notificationTitle", () => {
  it("prefers the chat title, then the sender name", () => {
    assert.equal(notificationTitle({title: " Family "}, "Mom"), "Family");
    assert.equal(notificationTitle({}, "Mom"), "Mom");
    assert.equal(notificationTitle({}), "Circumvent");
  });
});

describe("tapbacks and helpers", () => {
  it("maps v1 tapbacks to emoji", () => {
    assert.equal(tapbackEmoji("thumbsUp"), "👍");
    assert.equal(tapbackEmoji("heart"), "❤️");
    assert.equal(tapbackEmoji("laugh"), "😂");
  });

  it("validates message types and tapbacks", () => {
    assert.equal(isMessageType("text"), true);
    assert.equal(isMessageType("audio"), false);
    assert.equal(isTapback("heart"), true);
    assert.equal(isTapback("fire"), false);
  });

  it("filters token lists", () => {
    assert.deepEqual(stringList(["a", "", 3, "b"]), ["a", "b"]);
    assert.deepEqual(stringList("nope"), []);
  });

  it("reads FCM tokens from a list or a device map", () => {
    assert.deepEqual(tokenList(["tok-a", "tok-b"]), ["tok-a", "tok-b"]);
    assert.deepEqual(tokenList({"ios-1": "tok-a", "android-1": "tok-b", empty: ""}), ["tok-a", "tok-b"]);
    assert.deepEqual(tokenList(undefined), []);
  });
});
