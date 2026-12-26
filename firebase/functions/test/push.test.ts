import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {
  buildPushMessages,
  isDirectChat,
  isMessageType,
  isStaleTokenError,
  isTapback,
  notificationBody,
  notificationCopy,
  notificationTitle,
  recipientIds,
  senderPicture,
  staleTokensFromResponses,
  stringList,
  tapbackEmoji,
  tokenEntries,
  tokenList,
  uniqueTokens,
  unreadChatCount,
  unmutedRecipientIds,
  mentionCopy,
  mentionedMutedIds,
  mentionedUids,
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

describe("mentions", () => {
  const text = "Dinner? @Bob Lee @Cara";
  const mentions = {bob: "Bob Lee", cara: "Cara"};
  const chat = {memberIds: ["alice", "bob", "cara", "dan"], mutedBy: {bob: true, dan: true, alice: true}};

  it("finds the people whose name is in the text, with or without an @", () => {
    assert.deepEqual([...mentionedUids({type: "text", text, mentions})], ["bob", "cara"]);
    assert.deepEqual([...mentionedUids({type: "text", text: "Hi Bob Lee, Caraway", mentions})], ["bob"]);
    assert.deepEqual([...mentionedUids({type: "text", text: "Hi Bob", mentions})], []);
    const odd = {zoe: "Zoë", dee: "D. (Dee)", al: "Al"};
    assert.deepEqual([...mentionedUids({type: "text", text: "Zoë's, D. (Dee)! Él Aló", mentions: odd})], ["zoe", "dee"]);
  });

  it("ignores malformed mentions and other message types", () => {
    for (const bad of [undefined, null, "bob", ["bob"], {bob: 1}, {bob: ""}, {bob: " "}, {"": "Cara"}]) {
      assert.equal(mentionedUids({type: "text", text: "@ @Cara @1", mentions: bad}).size, 0);
    }
    assert.equal(mentionedUids({type: "image", text, mentions}).size, 0);
    assert.equal(mentionedUids({type: "text", mentions}).size, 0);
  });

  it("gets through a mute only for mentioned members, never twice or to the sender", () => {
    const message = {type: "text", senderId: "alice", text: `${text} @Al @Eve`, mentions: {...mentions, alice: "Al", eve: "Eve"}};
    // cara isn't muted, so unmutedRecipientIds already has her; eve isn't in the chat.
    assert.deepEqual(mentionedMutedIds(chat, message), ["bob"]);
    assert.deepEqual(unmutedRecipientIds(chat.memberIds, "alice", chat.mutedBy), ["cara"]);
  });

  it("tells mentioned people so, muted or not, and nobody else", () => {
    const message = {type: "text", senderId: "alice", text: "Bob Lee and Cara, dinner?", mentions};
    const group = {...chat, isGroup: true, title: " Family "};
    const recipients = [
      ...unmutedRecipientIds([...group.memberIds, "eve"], "alice", group.mutedBy), ...mentionedMutedIds(group, message),
    ];
    assert.deepEqual(recipients, ["cara", "eve", "bob"]);
    const copy = mentionCopy(group, message, " Alice ");
    assert.deepEqual(copy, {title: "Alice mentioned you in Family", body: "Bob Lee and Cara, dinner?"});
    const pushes = buildPushMessages({
      devices: recipients.map((uid) => ({uid, deviceId: "d", token: uid})),
      badges: new Map(),
      ...notificationCopy(group, message, "Alice"),
      mention: {uids: mentionedUids(message), ...copy!},
      chatId: "c",
      messageId: "m",
      senderId: "alice",
      mutedBy: group.mutedBy,
    });
    assert.deepEqual(pushes.map((push) => push.notification.title), [copy!.title, "Family", copy!.title]);
    assert.deepEqual(pushes.map((push) => push.apns.payload.aps.alert), pushes.map((push) => push.notification));
    assert.equal(pushes[1].notification.body, "Alice: Bob Lee and Cara, dinner?");
  });

  it("has mention text for groups without a name, not for one-to-one chats", () => {
    const message = {type: "text", text: "Hi Cara"};
    assert.equal(mentionCopy({isGroup: true}, message, "Alice")?.title, "Alice mentioned you");
    assert.equal(mentionCopy({isGroup: true, title: "Family"}, message)?.title, "You were mentioned in Family");
    assert.equal(mentionCopy({isGroup: false}, message, "Alice"), undefined);
  });

  it("doesn't let someone the person blocked through", () => {
    const message = {type: "text", senderId: "alice", text, mentions};
    assert.deepEqual(mentionedMutedIds(chat, message, ["bob"]), []);
    assert.deepEqual(mentionedMutedIds(chat, message, ["dan"]), ["bob"]);
  });
});

describe("notificationBody", () => {
  it("summarizes media messages", () => {
    assert.equal(notificationBody({type: "image"}), "Sent a photo");
    assert.equal(notificationBody({type: "video"}), "Sent a video");
    assert.equal(notificationBody({type: "audio"}), "Sent a voice message");
  });

  it("shows only the question of a poll", () => {
    const text = "Poll: Pizza or tacos?\n• Pizza\n• Tacos";
    const options = ["Pizza", "Tacos"];
    assert.equal(notificationBody({type: "text", text, poll: {question: "Pizza or tacos?", options}}), "Poll: Pizza or tacos?");
    assert.equal(notificationBody({type: "text", text, poll: {question: "a".repeat(300), options}}).length, 120);
    assert.equal(notificationBody({type: "text", text, poll: null}), text);
    assert.equal(notificationBody({type: "text", text, poll: {question: 5}}), text);
  });

  it("summarizes GIF messages, which are text messages with a gif map", () => {
    const gif = {url: "https://static.klipy.com/a.gif", width: 10, height: 10};
    assert.equal(notificationBody({type: "text", text: "GIF", gif}), "Sent a GIF");
    assert.equal(notificationBody({type: "text", text: "GIF"}), "GIF");
  });

  it("never uses a game card's text, which is for older app versions", () => {
    const text = "Ann started Trivia. Update Yak Yak to play.";
    for (const [level, title] of [["easy", "Easy"], ["medium", "Medium"], ["hard", "Hard"], ["mixed", "Mixed"]]) {
      const game = {id: "g", kind: "trivia", level};
      assert.equal(notificationBody({type: "text", text, game}), `Started a game of ${title} Trivia`);
    }
    const wordGuess = {type: "text", text: "Ann started Daily Word. Update Yak Yak to play.", game: {id: "g", kind: "wordGuess"}};
    assert.equal(notificationBody(wordGuess), "Started a game of Daily Word");
    const gemBlitz = {type: "text", text: "Ann started Gem Blitz. Update Yak Yak to play.", game: {id: "g", kind: "gemBlitz"}};
    assert.equal(notificationBody(gemBlitz), "Started a game of Gem Blitz");
    const wordHunt = {type: "text", text: "Ann started Word Rush. Update Yak Yak to play.", game: {id: "g", kind: "wordHunt"}};
    assert.equal(notificationBody(wordHunt), "Started a game of Word Rush");
    const links = {type: "text", text: "Ann started Four of a Kind. Update Yak Yak to play.", game: {id: "g", kind: "links"}};
    assert.equal(notificationBody(links), "Started a game of Four of a Kind");
    const sprint = {type: "text", text: "Ann started 2048 Sprint. Update Yak Yak to play.", game: {id: "g", kind: "sprint2048"}};
    assert.equal(notificationBody(sprint), "Started a game of 2048 Sprint");
    const sudoku = {type: "text", text: "Ann started Mini Sudoku. Update Yak Yak to play.", game: {id: "g", kind: "sudokuMini"}};
    assert.equal(notificationBody(sudoku), "Started a game of Mini Sudoku");
    const bomb = {type: "text", text: "Ann started Word Fuse. Update Yak Yak to play.", game: {id: "g", kind: "wordBomb"}};
    assert.equal(notificationBody(bomb), "Started a game of Word Fuse");
    const draw = {type: "text", text: "Ann started Doodle Guess. Update Yak Yak to play.", game: {id: "g", kind: "quickDraw"}};
    assert.equal(notificationBody(draw), "Started a game of Doodle Guess");
    assert.equal(notificationBody({type: "text", text, game: null}), text);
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
  it("formats one message per device with its owner's badge, Android channel, and chatId", () => {
    const messages = buildPushMessages({
      devices: [
        {uid: "bob", deviceId: "ios-1", token: "tok-a"},
        {uid: "cara", deviceId: "ios-2", token: "tok-b"},
        {uid: "dan", deviceId: "ios-3", token: "tok-c"},
      ],
      badges: new Map([["bob", 3], ["cara", 0]]),
      sounds: new Map([["cara", "chime.wav"]]),
      title: "Brenda",
      body: "Dinner at 6",
      chatId: "alice_bob",
      messageId: "m1",
      senderId: "alice",
      sentAtMs: 1700,
      mutedBy: {cara: true},
      type: "text",
    });
    const payload = messages[0];
    assert.deepEqual(messages.map((message) => message.token), ["tok-a", "tok-b", "tok-c"]);
    assert.equal(payload.notification.title, "Brenda");
    assert.equal(payload.data.chatId, "alice_bob");
    assert.equal(payload.data.senderId, "alice");
    assert.equal(payload.android.notification.channelId, "messages");
    // Someone who muted the chat gets a mention without a dot on the icon.
    assert.equal(messages[1].android.notification.channelId, "messages_muted");
    // The Android app reads this tag to clear the notification.
    assert.equal(payload.android.notification.tag, "chat/alice_bob/1700/m1");
    assert.equal(payload.apns.payload.aps.sound, "default");
    assert.equal(messages[1].apns.payload.aps.sound, "chime.wav");
    // The iOS app adds the Reply action to this category.
    assert.equal(payload.apns.payload.aps.category, "message");
    assert.equal(payload.apns.payload.aps.badge, 3);
    assert.equal(messages[1].apns.payload.aps.badge, 0);
    // Count unknown: no badge key, so the icon keeps the number it has.
    assert.equal("badge" in messages[2].apns.payload.aps, false);
    assert.equal(payload.apns.payload.aps.alert.body, "Dinner at 6");
  });
});

describe("sender picture on direct messages", () => {
  const photoURL = "https://firebasestorage.googleapis.com:443/v0/b/x/o/profilePhotos%2Falice%2F1.jpg?alt=media&token=t";
  const build = (directSender?: {photoURL?: string; color?: string}) => buildPushMessages({
    devices: [{uid: "bob", deviceId: "ios-1", token: "tok-a"}],
    badges: new Map(),
    title: "Alice",
    body: "Hi",
    chatId: "alice_bob",
    messageId: "m1",
    senderId: "alice",
    type: "text",
    directSender,
  })[0];

  it("marks direct messages for the iOS notification extension", () => {
    const push = build({photoURL, color: "#2E6150"});
    assert.equal(push.apns.payload.aps.mutableContent, true);
    assert.equal(push.apns.payload.aps.threadId, "alice_bob");
    assert.deepEqual(push.data, {
      chatId: "alice_bob", messageId: "m1", senderId: "alice", type: "text",
      directMessage: "true", senderPhotoURL: photoURL, senderColor: "#2E6150",
    });
  });

  it("still marks them when the sender has no photo, without undefined values FCM rejects", () => {
    const push = build({});
    assert.equal(push.data.directMessage, "true");
    assert.ok(Object.values(push.data).every((value) => typeof value === "string"));
  });

  it("wakes the iOS app for an Apple Watch only when there is a badge to pass on", () => {
    const [withBadge, without] = buildPushMessages({
      devices: [
        {uid: "bob", deviceId: "ios-1", token: "tok-a"},
        {uid: "cara", deviceId: "ios-2", token: "tok-b"},
      ],
      badges: new Map([["bob", 3]]),
      title: "Alice", body: "Hi", chatId: "alice_bob", messageId: "m1", senderId: "alice",
    });
    assert.equal(withBadge.apns.payload.aps.contentAvailable, true);
    assert.equal("contentAvailable" in without.apns.payload.aps, false);
  });

  it("leaves group messages as they were", () => {
    const push = build();
    assert.equal("directMessage" in push.data, false);
    assert.equal("mutableContent" in push.apns.payload.aps, false);
    assert.equal("threadId" in push.apns.payload.aps, false);
  });

  it("tells direct chats from groups, also groups without a name", () => {
    assert.equal(isDirectChat({isGroup: false}), true);
    assert.equal(isDirectChat({}), true);
    assert.equal(isDirectChat({isGroup: true}), false);
    assert.equal(isDirectChat({title: "Family"}), false);
  });

  it("only passes on photos in the app's own storage and valid colors", () => {
    assert.deepEqual(senderPicture({photoURL, avatarColor: "#2E6150"}), {photoURL, color: "#2E6150"});
    for (const other of ["https://example.com/a.jpg", "http://firebasestorage.googleapis.com/a.jpg",
      "https://firebasestorage.googleapis.com.example.com/a.jpg", "not a url", 7]) {
      assert.deepEqual(senderPicture({photoURL: other, avatarColor: "red"}), {});
    }
    assert.deepEqual(senderPicture(undefined), {});
  });
});

describe("unreadChatCount", () => {
  const at = (seconds: number, nanoseconds = 0) => ({seconds, nanoseconds});
  const incoming = {lastMessageAt: at(50, 500), lastMessageSenderId: "bob"};

  it("counts chats with a newer message from someone else", () => {
    assert.equal(unreadChatCount([
      incoming,
      {...incoming, lastReadAt: {bob: at(60)}},
      {...incoming, lastReadAt: {alice: at(49, 900)}},
      {...incoming, lastReadAt: {alice: at(50, 499)}},
    ], "alice"), 4);
  });

  it("skips read, muted, own, and empty chats", () => {
    assert.equal(unreadChatCount([
      {...incoming, lastReadAt: {alice: at(50, 500)}},
      {...incoming, lastReadAt: {alice: at(51)}},
      {...incoming, mutedBy: {alice: true}},
      {...incoming, lastMessageSenderId: "alice"},
      {},
    ], "alice"), 0);
  });

  it("counts chats marked unread since they were last read, also with an own last message", () => {
    const own = {...incoming, lastMessageSenderId: "alice"};
    const read = {...incoming, lastReadAt: {alice: at(60)}};
    assert.equal(unreadChatCount([
      {...read, markedUnreadAt: {alice: at(60, 1)}},
      {...own, markedUnreadAt: {alice: at(61)}},
    ], "alice"), 2);
    assert.equal(unreadChatCount([
      {...read, markedUnreadAt: {alice: at(59)}},
      {...read, markedUnreadAt: {bob: at(61)}},
      {...read, markedUnreadAt: {alice: at(61)}, mutedBy: {alice: true}},
      {markedUnreadAt: {alice: at(61)}},
    ], "alice"), 0);
  });

  it("leaves out chats deleted from the list until their next message", () => {
    assert.equal(unreadChatCount([
      {...incoming, hiddenAt: {alice: incoming.lastMessageAt}},
      {...incoming, hiddenAt: {alice: at(1000)}, markedUnreadAt: {alice: at(999)}},
    ], "alice"), 0);
    assert.equal(unreadChatCount([
      {...incoming, hiddenAt: {alice: at(1)}},
      {...incoming, hiddenAt: {bob: at(1000)}},
    ], "alice"), 2);
  });

  it("still counts chats muted by someone else or unmuted again", () => {
    assert.equal(unreadChatCount([
      {...incoming, mutedBy: {bob: true}},
      {...incoming, mutedBy: {alice: false}},
    ], "alice"), 2);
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

describe("tapbacks and helpers", () => {
  it("maps v1 tapbacks to emoji", () => {
    assert.equal(tapbackEmoji("thumbsUp"), "👍");
    assert.equal(tapbackEmoji("heart"), "❤️");
    assert.equal(tapbackEmoji("laugh"), "😂");
    assert.equal(tapbackEmoji("🎉"), "🎉");
  });

  it("validates message types and tapbacks", () => {
    assert.equal(isMessageType("text"), true);
    assert.equal(isMessageType("audio"), true);
    assert.equal(isMessageType("sticker"), false);
    assert.equal(isTapback("heart"), true);
    for (const value of ["👎", "😮", "🙏", "👏", "❤️", "👍🏽", "👨‍👩‍👧‍👦", "🇺🇸", "1️⃣", "🏴󠁧󠁢󠁥󠁮󠁧󠁿"]) {
      assert.equal(isTapback(value), true, value);
    }
    for (const value of ["fire", "", "5", "🎉🎉", "🎉 yes", "toString", "\u{1F389}\u{200D}", 3, null]) {
      assert.equal(isTapback(value), false, String(value));
    }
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
