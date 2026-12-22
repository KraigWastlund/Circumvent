import {readFileSync} from "node:fs";
import {dirname, resolve} from "node:path";
import {fileURLToPath} from "node:url";
import {after, before, beforeEach, describe, it} from "node:test";
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from "@firebase/rules-unit-testing";
import {
  deleteField,
  doc,
  getDoc,
  serverTimestamp,
  setDoc,
  updateDoc,
} from "firebase/firestore";

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = "circumvent-rules-test";
const ALICE = "alice";
const BOB = "bob";
const CARA = "cara";
const ALICE_PHONE = "+15555550100";
const BOB_PHONE = "+15555550101";
const CARA_PHONE = "+15555550102";

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

function authed(uid, phone) {
  return testEnv.authenticatedContext(uid, {phone_number: phone}).firestore();
}

function userDoc(uid, phone, name = "Member") {
  return {
    uid,
    displayName: name,
    phoneNumber: phone,
    avatarColor: "#2E6150",
    fcmTokens: {},
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  };
}

function publicDoc(uid, name = "Member") {
  return {
    uid,
    displayName: name,
    avatarColor: "#2E6150",
    updatedAt: serverTimestamp(),
  };
}

async function seedFamily() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    for (const [uid, phone, name] of [
      [ALICE, ALICE_PHONE, "Alice"],
      [BOB, BOB_PHONE, "Bob"],
      [CARA, CARA_PHONE, "Cara"],
    ]) {
      await setDoc(doc(db, "users", uid), {
        uid,
        displayName: name,
        phoneNumber: phone,
        avatarColor: "#2E6150",
        fcmTokens: {},
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      await setDoc(doc(db, "publicProfiles", uid), {
        uid,
        displayName: name,
        avatarColor: "#2E6150",
        updatedAt: new Date(),
      });
      await setDoc(doc(db, "phoneNumbers", phone), {uid, displayName: name});
    }
  });
}

function dmChat() {
  return {
    memberIds: [ALICE, BOB],
    memberPhones: {[ALICE]: ALICE_PHONE, [BOB]: BOB_PHONE},
    isGroup: false,
    dmKey: `${ALICE}_${BOB}`,
    createdBy: ALICE,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  };
}

function groupChat() {
  return {
    memberIds: [ALICE, BOB, CARA],
    memberPhones: {[ALICE]: ALICE_PHONE, [BOB]: BOB_PHONE, [CARA]: CARA_PHONE},
    isGroup: true,
    title: "Family",
    createdBy: ALICE,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  };
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: readFileSync(resolve(__dirname, "../firestore.rules"), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
  });
});

beforeEach(async () => {
  await testEnv.clearFirestore();
});

after(async () => {
  await testEnv.cleanup();
});

describe("users/{uid}", () => {
  it("lets an owner create and read their profile", async () => {
    const db = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(doc(db, "users", ALICE), userDoc(ALICE, ALICE_PHONE, "Alice")));
    await assertSucceeds(getDoc(doc(db, "users", ALICE)));
  });

  it("denies reading another user's private profile", async () => {
    await seedFamily();
    const db = authed(BOB, BOB_PHONE);
    await assertFails(getDoc(doc(db, "users", ALICE)));
  });

  it("denies unauthenticated profile writes", async () => {
    const db = testEnv.unauthenticatedContext().firestore();
    await assertFails(setDoc(doc(db, "users", ALICE), userDoc(ALICE, ALICE_PHONE)));
  });

  it("denies creating a profile for a different uid or phone", async () => {
    const db = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(db, "users", BOB), userDoc(BOB, BOB_PHONE, "Bob")));
    await assertFails(setDoc(doc(db, "users", ALICE), userDoc(ALICE, BOB_PHONE, "Alice")));
  });

  it("lets the owner update display name but not phone number", async () => {
    await seedFamily();
    const db = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(db, "users", ALICE), {
      displayName: "Ali",
      updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(db, "users", ALICE), {
      phoneNumber: "+15555550999",
      updatedAt: serverTimestamp(),
    }));
  });
});

describe("publicProfiles and phoneNumbers", () => {
  it("lets authenticated users read public profiles and phone lookups", async () => {
    await seedFamily();
    const db = authed(BOB, BOB_PHONE);
    await assertSucceeds(getDoc(doc(db, "publicProfiles", ALICE)));
    await assertSucceeds(getDoc(doc(db, "phoneNumbers", ALICE_PHONE)));
  });

  it("lets the owner write their public profile and phone mapping", async () => {
    const db = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(doc(db, "publicProfiles", ALICE), publicDoc(ALICE, "Alice")));
    await assertSucceeds(setDoc(doc(db, "phoneNumbers", ALICE_PHONE), {
      uid: ALICE,
      displayName: "Alice",
    }));
  });

  it("allows an optional https photoURL on the public profile", async () => {
    const db = authed(ALICE, ALICE_PHONE);
    const url = "https://firebasestorage.googleapis.com/v0/b/demo/o/profilePhotos%2Falice%2Fa.jpg?alt=media";
    await assertSucceeds(setDoc(doc(db, "publicProfiles", ALICE), {...publicDoc(ALICE, "Alice"), photoURL: url}));
    await assertSucceeds(updateDoc(doc(db, "publicProfiles", ALICE), {
      photoURL: deleteField(),
      updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(db, "publicProfiles", ALICE), {
      photoURL: url,
      updatedAt: serverTimestamp(),
    }));
  });

  it("denies invalid photoURL values on the public profile", async () => {
    const db = authed(ALICE, ALICE_PHONE);
    const ref = doc(db, "publicProfiles", ALICE);
    await assertFails(setDoc(ref, {...publicDoc(ALICE, "Alice"), photoURL: "http://example.com/a.jpg"}));
    await assertFails(setDoc(ref, {...publicDoc(ALICE, "Alice"), photoURL: `https://${"a".repeat(500)}`}));
    await assertFails(setDoc(ref, {...publicDoc(ALICE, "Alice"), photoURL: 42}));
    await assertFails(setDoc(ref, {...publicDoc(ALICE, "Alice"), extra: "nope"}));
  });

  it("denies setting a photoURL on someone else's public profile", async () => {
    await seedFamily();
    const db = authed(BOB, BOB_PHONE);
    await assertFails(updateDoc(doc(db, "publicProfiles", ALICE), {
      photoURL: "https://example.com/a.jpg",
      updatedAt: serverTimestamp(),
    }));
  });

  it("denies writing someone else's phone mapping", async () => {
    const db = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(db, "phoneNumbers", BOB_PHONE), {
      uid: ALICE,
      displayName: "Alice",
    }));
    await assertFails(setDoc(doc(db, "publicProfiles", BOB), publicDoc(BOB, "Bob")));
  });
});

describe("chats/{chatId}", () => {
  it("lets a member create and read a deterministic 1:1 chat", async () => {
    await seedFamily();
    const db = authed(ALICE, ALICE_PHONE);
    const chatId = `${ALICE}_${BOB}`;
    await assertSucceeds(setDoc(doc(db, "chats", chatId), dmChat()));
    await assertSucceeds(getDoc(doc(db, "chats", chatId)));
  });

  it("denies a 1:1 chat whose id is not the dmKey", async () => {
    await seedFamily();
    const db = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(db, "chats", "random-id"), dmChat()));
  });

  it("denies non-members reading a chat", async () => {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", `${ALICE}_${BOB}`), {
        ...dmChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
      });
    });
    const db = authed(CARA, CARA_PHONE);
    await assertFails(getDoc(doc(db, "chats", `${ALICE}_${BOB}`)));
  });

  it("lets a group member rename, add a member, and leave", async () => {
    await seedFamily();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(doc(alice, "chats", "group-1"), groupChat()));
    await assertSucceeds(updateDoc(doc(alice, "chats", "group-1"), {
      title: "Wastlunds",
      updatedAt: serverTimestamp(),
    }));

    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "users", "dana"), {
        uid: "dana",
        displayName: "Dana",
        phoneNumber: "+15555550103",
        avatarColor: "#2E6150",
        createdAt: new Date(),
        updatedAt: new Date(),
      });
    });

    await assertSucceeds(updateDoc(doc(alice, "chats", "group-1"), {
      memberIds: [ALICE, BOB, CARA, "dana"],
      memberPhones: {
        [ALICE]: ALICE_PHONE,
        [BOB]: BOB_PHONE,
        [CARA]: CARA_PHONE,
        dana: "+15555550103",
      },
      updatedAt: serverTimestamp(),
    }));

    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(updateDoc(doc(bob, "chats", "group-1"), {
      memberIds: [ALICE, CARA, "dana"],
      memberPhones: {
        [ALICE]: ALICE_PHONE,
        [CARA]: CARA_PHONE,
        dana: "+15555550103",
      },
      updatedAt: serverTimestamp(),
    }));
  });

  it("denies removing someone else from a group", async () => {
    await seedFamily();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(doc(alice, "chats", "group-1"), groupChat()));
    await assertFails(updateDoc(doc(alice, "chats", "group-1"), {
      memberIds: [ALICE, BOB],
      memberPhones: {[ALICE]: ALICE_PHONE, [BOB]: BOB_PHONE},
      updatedAt: serverTimestamp(),
    }));
  });
});

describe("chats/{chatId}/messages/{messageId}", () => {
  async function seedDm() {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", `${ALICE}_${BOB}`), {
        ...dmChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
      });
    });
  }

  it("lets a member send a text message as themselves", async () => {
    await seedDm();
    const db = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(doc(db, "chats", `${ALICE}_${BOB}`, "messages", "m1"), {
      senderId: ALICE,
      type: "text",
      text: "Dinner at 6",
      createdAt: serverTimestamp(),
    }));
    await assertSucceeds(getDoc(doc(db, "chats", `${ALICE}_${BOB}`, "messages", "m1")));
  });

  it("denies sending as another user or reading as a non-member", async () => {
    await seedDm();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(alice, "chats", `${ALICE}_${BOB}`, "messages", "m2"), {
      senderId: BOB,
      type: "text",
      text: "Nope",
      createdAt: serverTimestamp(),
    }));

    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", `${ALICE}_${BOB}`, "messages", "m3"), {
        senderId: ALICE,
        type: "text",
        text: "Hi",
        createdAt: new Date(),
      });
    });
    const cara = authed(CARA, CARA_PHONE);
    await assertFails(getDoc(doc(cara, "chats", `${ALICE}_${BOB}`, "messages", "m3")));
  });

  it("lets a member update chat last-message metadata", async () => {
    await seedDm();
    const db = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(db, "chats", `${ALICE}_${BOB}`), {
      lastMessageText: "Dinner at 6",
      lastMessageSenderId: ALICE,
      lastMessageAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }));
  });
});

describe("M2 typing, read receipts, mute, and reactions", () => {
  const chatId = `${ALICE}_${BOB}`;

  async function seedDm() {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId), {
        ...dmChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "m1"), {
        senderId: ALICE,
        type: "text",
        text: "Hi",
        createdAt: new Date(),
      });
    });
  }

  it("lets a member write only their own typingAt, lastReadAt, and mutedBy", async () => {
    await seedDm();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {
      [`typingAt.${ALICE}`]: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {
      [`lastReadAt.${ALICE}`]: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {
      [`mutedBy.${ALICE}`]: true,
    }));
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {
      [`typingAt.${ALICE}`]: deleteField(),
    }));
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {
      [`mutedBy.${ALICE}`]: false,
    }));
  });

  it("denies writing another member's typing, read, or mute keys", async () => {
    await seedDm();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(doc(alice, "chats", chatId), {
      [`typingAt.${BOB}`]: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(alice, "chats", chatId), {
      [`lastReadAt.${BOB}`]: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(alice, "chats", chatId), {
      [`mutedBy.${BOB}`]: true,
    }));
  });

  it("denies a non-member updating presence fields", async () => {
    await seedDm();
    const cara = authed(CARA, CARA_PHONE);
    await assertFails(updateDoc(doc(cara, "chats", chatId), {
      [`typingAt.${CARA}`]: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(cara, "chats", chatId), {
      [`lastReadAt.${CARA}`]: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(cara, "chats", chatId), {
      [`mutedBy.${CARA}`]: true,
    }));
  });

  it("lets a member set, switch, and clear only their own reaction", async () => {
    await seedDm();
    const bob = authed(BOB, BOB_PHONE);
    const message = doc(bob, "chats", chatId, "messages", "m1");
    await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: "heart"}));
    await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: "😂"}));
    await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: "thumbsUp"}));
    await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: deleteField()}));
  });

  it("denies invalid reactions and writing someone else's reaction", async () => {
    await seedDm();
    const bob = authed(BOB, BOB_PHONE);
    const message = doc(bob, "chats", chatId, "messages", "m1");
    await assertFails(updateDoc(message, {[`reactions.${BOB}`]: "fire"}));
    await assertFails(updateDoc(message, {[`reactions.${ALICE}`]: "heart"}));

    const cara = authed(CARA, CARA_PHONE);
    await assertFails(updateDoc(doc(cara, "chats", chatId, "messages", "m1"), {
      [`reactions.${CARA}`]: "heart",
    }));
  });

  it("lets the owner persist and clear fcmTokens", async () => {
    await seedFamily();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(alice, "users", ALICE), {
      fcmTokens: {"ios-1": "token-a"},
      updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(doc(alice, "users", ALICE), {
      fcmTokens: {},
      updatedAt: serverTimestamp(),
    }));
    const bob = authed(BOB, BOB_PHONE);
    await assertFails(updateDoc(doc(bob, "users", ALICE), {
      fcmTokens: {"android-1": "stolen"},
      updatedAt: serverTimestamp(),
    }));
  });
});

describe("M3 image and video messages", () => {
  const chatId = `${ALICE}_${BOB}`;
  const groupId = "group-1";

  async function seedChats() {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId), {
        ...dmChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      await setDoc(doc(context.firestore(), "chats", groupId), {
        ...groupChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
      });
    });
  }

  function imageMessage(sender, chat, id, extra = {}) {
    return {
      senderId: sender,
      type: "image",
      mediaPath: `chats/${chat}/media/${sender}/${id}.jpg`,
      thumbnailPath: `chats/${chat}/media/${sender}/${id}_thumb.jpg`,
      contentType: "image/jpeg",
      width: 2048,
      height: 1536,
      sizeBytes: 812345,
      createdAt: serverTimestamp(),
      ...extra,
    };
  }

  function videoMessage(sender, chat, id, extra = {}) {
    return {
      senderId: sender,
      type: "video",
      mediaPath: `chats/${chat}/media/${sender}/${id}.mp4`,
      thumbnailPath: `chats/${chat}/media/${sender}/${id}_thumb.jpg`,
      contentType: "video/mp4",
      width: 1280,
      height: 720,
      durationSeconds: 12.5,
      sizeBytes: 9_000_000,
      createdAt: serverTimestamp(),
      ...extra,
    };
  }

  it("lets a member send image and video messages with metadata", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(
      doc(alice, "chats", chatId, "messages", "img1"),
      imageMessage(ALICE, chatId, "img1"),
    ));
    await assertSucceeds(setDoc(
      doc(alice, "chats", chatId, "messages", "vid1"),
      videoMessage(ALICE, chatId, "vid1"),
    ));
    const cara = authed(CARA, CARA_PHONE);
    await assertSucceeds(setDoc(
      doc(cara, "chats", groupId, "messages", "img2"),
      imageMessage(CARA, groupId, "img2"),
    ));
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(getDoc(doc(bob, "chats", chatId, "messages", "vid1")));
  });

  it("accepts a minimal media message with only mediaPath", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(doc(alice, "chats", chatId, "messages", "img3"), {
      senderId: ALICE,
      type: "image",
      mediaPath: `chats/${chatId}/media/${ALICE}/img3.jpg`,
      createdAt: serverTimestamp(),
    }));
  });

  it("denies non-members sending or reading media messages", async () => {
    await seedChats();
    const cara = authed(CARA, CARA_PHONE);
    await assertFails(setDoc(
      doc(cara, "chats", chatId, "messages", "img1"),
      imageMessage(CARA, chatId, "img1"),
    ));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "img9"), {
        ...imageMessage(ALICE, chatId, "img9"),
        createdAt: new Date(),
      });
    });
    await assertFails(getDoc(doc(cara, "chats", chatId, "messages", "img9")));
  });

  it("denies media paths outside this chat or the sender's folder", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    const messages = (id) => doc(alice, "chats", chatId, "messages", id);
    await assertFails(setDoc(messages("a"), imageMessage(ALICE, chatId, "a", {
      mediaPath: `chats/${groupId}/media/${ALICE}/a.jpg`,
    })));
    await assertFails(setDoc(messages("b"), imageMessage(ALICE, chatId, "b", {
      mediaPath: `chats/${chatId}/media/${BOB}/b.jpg`,
    })));
    await assertFails(setDoc(messages("c"), imageMessage(ALICE, chatId, "c", {
      thumbnailPath: `chats/${chatId}/media/${BOB}/c_thumb.jpg`,
    })));
    await assertFails(setDoc(messages("d"), imageMessage(ALICE, chatId, "d", {
      mediaPath: `chats/${chatId}/media/${ALICE}/../d.jpg`,
    })));
    await assertFails(setDoc(messages("e"), imageMessage(ALICE, chatId, "e", {
      mediaPath: `users/${ALICE}/e.jpg`,
    })));
  });

  it("denies mismatched extensions and content types", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    const messages = (id) => doc(alice, "chats", chatId, "messages", id);
    await assertFails(setDoc(messages("a"), imageMessage(ALICE, chatId, "a", {
      mediaPath: `chats/${chatId}/media/${ALICE}/a.mp4`,
    })));
    await assertFails(setDoc(messages("b"), videoMessage(ALICE, chatId, "b", {
      mediaPath: `chats/${chatId}/media/${ALICE}/b.jpg`,
    })));
    await assertFails(setDoc(messages("c"), imageMessage(ALICE, chatId, "c", {
      contentType: "image/gif",
    })));
    await assertFails(setDoc(messages("d"), videoMessage(ALICE, chatId, "d", {
      contentType: "image/jpeg",
    })));
    await assertFails(setDoc(messages("e"), imageMessage(ALICE, chatId, "e", {
      thumbnailPath: `chats/${chatId}/media/${ALICE}/e_thumb.png`,
    })));
  });

  it("denies oversize or malformed media metadata", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    const messages = (id) => doc(alice, "chats", chatId, "messages", id);
    await assertFails(setDoc(messages("a"), imageMessage(ALICE, chatId, "a", {
      sizeBytes: 15 * 1024 * 1024,
    })));
    await assertFails(setDoc(messages("b"), videoMessage(ALICE, chatId, "b", {
      sizeBytes: 50 * 1024 * 1024,
    })));
    await assertFails(setDoc(messages("c"), imageMessage(ALICE, chatId, "c", {width: 0})));
    await assertFails(setDoc(messages("d"), imageMessage(ALICE, chatId, "d", {height: "tall"})));
    await assertFails(setDoc(messages("e"), imageMessage(ALICE, chatId, "e", {durationSeconds: 3})));
    await assertFails(setDoc(messages("f"), videoMessage(ALICE, chatId, "f", {durationSeconds: -1})));
    await assertFails(setDoc(messages("g"), imageMessage(ALICE, chatId, "g", {gifUrl: "https://x"})));
    await assertFails(setDoc(messages("h"), {
      senderId: ALICE,
      type: "image",
      createdAt: serverTimestamp(),
    }));
  });

  it("denies media metadata on text messages", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(alice, "chats", chatId, "messages", "t1"), {
      senderId: ALICE,
      type: "text",
      text: "hi",
      width: 100,
      createdAt: serverTimestamp(),
    }));
    await assertFails(setDoc(doc(alice, "chats", chatId, "messages", "t2"), {
      senderId: ALICE,
      type: "text",
      text: "hi",
      thumbnailPath: `chats/${chatId}/media/${ALICE}/t2.jpg`,
      createdAt: serverTimestamp(),
    }));
  });

  it("lets members react to media but not rewrite its paths", async () => {
    await seedChats();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "img1"), {
        ...imageMessage(ALICE, chatId, "img1"),
        createdAt: new Date(),
      });
    });
    const bob = authed(BOB, BOB_PHONE);
    const message = doc(bob, "chats", chatId, "messages", "img1");
    await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: "heart"}));
    await assertFails(updateDoc(message, {mediaPath: `chats/${chatId}/media/${BOB}/x.jpg`}));
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(doc(alice, "chats", chatId, "messages", "img1"), {
      thumbnailPath: `chats/${chatId}/media/${ALICE}/other.jpg`,
    }));
  });

  it("lets the sender update chat preview to Photo / Video", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {
      lastMessageText: "Photo",
      lastMessageSenderId: ALICE,
      lastMessageAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }));
  });
});
