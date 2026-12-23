import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {
  chatKey,
  handleGetChatKeys,
  isSealed,
  readableMessage,
  seal,
  sealedMessageFields,
  sealedPreview,
  unseal,
} from "../src/messageCrypto";
import {mentionedUids, notificationBody} from "../src/push";

const master = Buffer.from(Array.from({length: 32}, (_, index) => index)).toString("base64");
const key = () => chatKey(master, "chat-1");

describe("message encryption", () => {
  it("reads back what it wrote, differently each time", () => {
    for (const text of ["Hi", "Grüße 👨‍👩‍👧 مرحبا", "a".repeat(4000)]) {
      const sealed = seal(text, key());
      assert.ok(isSealed(sealed));
      assert.ok(!sealed.includes(text));
      assert.notEqual(sealed, seal(text, key()));
      assert.equal(unseal(sealed, key()), text);
    }
  });

  // The same values are in MessageCipherTests.swift.
  it("uses the same keys and format as the apps", () => {
    assert.equal(key().toString("base64"), "db5ADIksZ6H1f+TX4vm4GbZ1gbdyDK9Lt1iv0ulGlK4=");
    assert.equal(unseal("yy1:Vgw4P1xpgUBrvfCpumV/XRghffnT9wM6WP8fcPNWzrAV4NyDpz4jkQGMF78z", key()), "Dinner at 6? 🍕");
  });

  it("refuses another chat's text, changed text and a bad master key", () => {
    const sealed = seal("Hi", key());
    assert.equal(unseal(sealed, chatKey(master, "chat-2")), null);
    const bytes = Buffer.from(sealed.slice(4), "base64");
    bytes[13] ^= 1;
    assert.equal(unseal(`yy1:${bytes.toString("base64")}`, key()), null);
    assert.throws(() => chatKey("c2hvcnQ=", "chat-1"));
    assert.throws(() => chatKey("", "chat-1"));
  });

  it("tells typed text from encrypted text", () => {
    for (const text of ["", "Hello", "yy1:", "yy1:hello", "yy1:aGk=", null, 3]) {
      assert.ok(!isSealed(text));
    }
  });

  it("encrypts only what people wrote and only once", () => {
    const poll = {question: "Pizza?", options: ["Yes", "No"]};
    const sealed = sealedMessageFields({type: "text", text: "Poll: Pizza?", poll}, key);
    assert.ok(sealed);
    assert.ok(!/Pizza|Yes/.test(JSON.stringify(sealed)));
    assert.equal(sealedMessageFields({type: "text", ...sealed}, key), null);
    assert.deepEqual(readableMessage({type: "text", ...sealed}, key), {type: "text", text: "Poll: Pizza?", poll});

    assert.equal(sealedMessageFields({type: "text", text: "GIF", gif: {url: "x"}}, key), null);
    assert.equal(sealedMessageFields({type: "memberAdded", text: "A added B"}, key), null);
    assert.equal(sealedMessageFields({type: "image", mediaPath: "x"}, key), null);
    assert.equal(sealedMessageFields({type: "text", deleted: true}, key), null);
    assert.equal(sealedMessageFields(undefined, key), null);

    assert.equal(unseal(sealedPreview("Hi", key) ?? "", key()), "Hi");
    assert.equal(sealedPreview(seal("Hi", key()), key), null);
    assert.equal(sealedPreview("Message deleted", key), null);
    assert.equal(sealedPreview(undefined, key), null);
  });

  it("keeps the text and mentions in notifications", () => {
    const stored = {type: "text", text: seal("Hi @Ann", key()), mentions: {ann: "Ann"}};
    const message = readableMessage(stored, key);
    assert.equal(notificationBody(message), "Hi @Ann");
    assert.deepEqual([...mentionedUids(message)], ["ann"]);
    // Never the encrypted text.
    const unreadable = readableMessage(stored, () => chatKey(master, "chat-2"));
    assert.equal(notificationBody(unreadable), "New message");
  });

  it("doesn't need the key for plain text", () => {
    const noKey = () => assert.fail("asked for the key");
    assert.equal(readableMessage({type: "text", text: "Hi"}, noKey).text, "Hi");
  });
});

describe("getChatKeys", () => {
  const deps = {
    listChatIds: async (uid: string) => uid === "ann" ? ["chat-1"] : [],
    isEncryptionOn: async () => true,
    masterKey: () => master,
  };

  it("gives members the keys of their own chats", async () => {
    assert.deepEqual(await handleGetChatKeys({auth: {uid: "ann"}, data: null}, deps), {
      keys: {"chat-1": key().toString("base64")},
      encrypt: true,
    });
    assert.deepEqual((await handleGetChatKeys({auth: {uid: "bob"}, data: null}, deps)).keys, {});
  });

  it("refuses someone who isn't signed in", async () => {
    await assert.rejects(handleGetChatKeys({data: null}, deps));
  });
});
