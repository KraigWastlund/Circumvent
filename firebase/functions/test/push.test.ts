import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {
  buildMulticastPayload,
  isMessageType,
  isStaleTokenError,
  isTapback,
  notificationBody,
  notificationCopy,
  notificationTitle,
  recipientIds,
  sendFailures,
  staleTokensFromResponses,
  stringList,
  tapbackEmoji,
  tokenEntries,
  tokenList,
  uniqueTokens,
  unmutedRecipientIds,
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

describe("unmutedRecipientIds", () => {
  it("suppresses muted recipients and still excludes the sender", () => {
    assert.deepEqual(
      unmutedRecipientIds(["alice", "bob", "cara"], "alice", {bob: true, cara: false}),
      ["cara"],
    );
  });

  it("treats a missing mute map as unmuted", () => {
    assert.deepEqual(unmutedRecipientIds(["alice", "bob"], "alice", undefined), ["bob"]);
  });
});

describe("notificationBody", () => {
  it("summarizes media messages", () => {
    assert.equal(notificationBody({type: "image"}), "Sent a photo");
    assert.equal(notificationBody({type: "video"}), "Sent a video");
    assert.equal(notificationBody({type: "audio"}), "Sent a voice message");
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
    assert.equal(notificationTitle({}), "Yak Yak");
  });
});

describe("notificationCopy", () => {
  it("uses the sender name for 1:1 chats", () => {
    assert.deepEqual(
      notificationCopy({isGroup: false}, {type: "text", text: "On my way"}, "Brenda"),
      {title: "Brenda", body: "On my way"},
    );
  });

  it("prefixes the sender on group chats and uses media fallbacks", () => {
    assert.deepEqual(
      notificationCopy({isGroup: true, title: "Family"}, {type: "image"}, "Logan"),
      {title: "Family", body: "Logan: Sent a photo"},
    );
  });
});

describe("FCM fan-out payload", () => {
  it("formats multicast payloads with APNs, Android channel, and chatId", () => {
    const payload = buildMulticastPayload({
      tokens: ["tok-a", "tok-b"],
      title: "Brenda",
      body: "Dinner at 6",
      chatId: "alice_bob",
      messageId: "m1",
      type: "text",
    });
    assert.deepEqual(payload.tokens, ["tok-a", "tok-b"]);
    assert.equal(payload.notification.title, "Brenda");
    assert.equal(payload.data.chatId, "alice_bob");
    assert.equal(payload.android.notification.channelId, "messages");
    assert.equal(payload.apns.payload.aps.sound, "default");
    assert.equal(payload.apns.payload.aps.badge, 1);
    assert.equal(payload.apns.payload.aps.alert.body, "Dinner at 6");
  });
});

describe("stale token pruning", () => {
  it("selects unregistered and invalid tokens from multicast results", () => {
    const entries = [
      {uid: "bob", deviceId: "ios-1", token: "good"},
      {uid: "bob", deviceId: "ios-2", token: "gone"},
      {uid: "cara", deviceId: "android-1", token: "bad"},
    ];
    const stale = staleTokensFromResponses(entries, [
      {success: true},
      {success: false, error: {code: "messaging/registration-token-not-registered"}},
      {success: false, error: {code: "messaging/invalid-registration-token"}},
    ]);
    assert.deepEqual(stale.map((entry) => entry.token), ["gone", "bad"]);
    assert.equal(isStaleTokenError("messaging/registration-token-not-registered"), true);
    assert.equal(isStaleTokenError("messaging/internal-error"), false);
  });
});

describe("sendFailures", () => {
  it("reports the error per failed device without the token", () => {
    const entries = [
      {uid: "bob", deviceId: "ios-1", token: "ok"},
      {uid: "bob", deviceId: "ios-2", token: "secret"},
      {uid: "cara", deviceId: "ios-3", token: "secret-2"},
    ];
    assert.deepEqual(sendFailures(entries, [
      {success: true},
      {success: false, error: {code: "messaging/third-party-auth-error", message: "Invalid APNs credential."}},
      {success: false},
    ]), [
      {uid: "bob", deviceId: "ios-2", code: "messaging/third-party-auth-error", message: "Invalid APNs credential."},
      {uid: "cara", deviceId: "ios-3", code: "unknown", message: ""},
    ]);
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
    assert.equal(isMessageType("audio"), true);
    assert.equal(isMessageType("sticker"), false);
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
    assert.deepEqual(
      tokenEntries("bob", {"ios-1": "tok-a"}).map((entry) => entry.deviceId),
      ["ios-1"],
    );
    assert.equal(uniqueTokens([
      {uid: "bob", deviceId: "a", token: "same"},
      {uid: "cara", deviceId: "b", token: "same"},
    ]).length, 1);
  });
});
