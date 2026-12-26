import assert from "node:assert/strict";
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
  FieldPath,
  arrayRemove,
  arrayUnion,
  collection,
  collectionGroup,
  deleteDoc,
  deleteField,
  doc,
  getDoc,
  getDocs,
  increment,
  onSnapshot,
  query,
  runTransaction,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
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

/** The same chat without the legacy phone numbers, as the app writes it now. */
function withoutPhones(chat) {
  const {memberPhones, ...rest} = chat;
  return rest;
}

/** Groups are created by the server. */
async function seedGroup(chat = groupChat(), id = "group-1") {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), "chats", id), {
      ...chat,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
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

describe("bubble font color", () => {
  it("can be set and cleared on both profile documents, only as #RRGGBB", async () => {
    await seedFamily();
    const db = authed(ALICE, ALICE_PHONE);
    for (const path of ["users", "publicProfiles"]) {
      const ref = doc(db, path, ALICE);
      const save = (bubbleTextColor) => updateDoc(ref, {bubbleTextColor, updatedAt: serverTimestamp()});
      await assertSucceeds(save("#FFE066"));
      for (const invalid of ["yellow", "#FFF", "#FFE066FF", "", 7, null]) {
        await assertFails(save(invalid));
      }
      await assertSucceeds(save(deleteField()));
      // Clearing it when it isn't set: every save on Auto does this.
      await assertSucceeds(save(deleteField()));
    }
  });
});

describe("display names in chats", () => {
  const dmId = `${ALICE}_${BOB}`;
  const groupId = "group-1";
  const seedChats = (extra = {}) => testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    const times = {createdAt: new Date(), updatedAt: new Date()};
    await setDoc(doc(db, "chats", dmId), {...dmChat(), ...times, ...extra});
    await setDoc(doc(db, "chats", groupId), {...groupChat(), ...times, ...extra});
  });
  const INVALID = ["", "x".repeat(41), 7, null, ["Ali"], {name: "Ali"}];

  it("lets people set and clear the one on their own profile documents", async () => {
    await seedFamily();
    const db = authed(ALICE, ALICE_PHONE);
    for (const path of ["users", "publicProfiles"]) {
      const save = (chatDisplayName, uid = ALICE) =>
        updateDoc(doc(db, path, uid), {chatDisplayName, updatedAt: serverTimestamp()});
      await assertSucceeds(save("x".repeat(40)));
      for (const invalid of INVALID) {
        await assertFails(save(invalid));
      }
      await assertFails(save("Bobby", BOB));
      await assertSucceeds(save(deleteField()));
      await assertSucceeds(save(deleteField()));
    }
  });

  it("lets members set, change and clear only their own in a chat", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    const bob = authed(BOB, BOB_PHONE);
    for (const chatId of [dmId, groupId]) {
      const save = (db, uid, name) => updateDoc(doc(db, "chats", chatId), {[`memberDisplayNames.${uid}`]: name});
      await assertSucceeds(save(alice, ALICE, "Ali"));
      await assertSucceeds(save(bob, BOB, "Bobby"));
      await assertSucceeds(save(alice, ALICE, "Al"));
      await assertFails(save(alice, BOB, "Silly"));
      await assertFails(save(alice, BOB, deleteField()));
      await assertFails(save(alice, "stranger", "Hi"));
      for (const invalid of INVALID) {
        await assertFails(save(alice, ALICE, invalid));
      }
      const chat = doc(alice, "chats", chatId);
      await assertFails(updateDoc(chat, {memberDisplayNames: {[ALICE]: "Al"}}));
      await assertFails(updateDoc(chat, {memberDisplayNames: deleteField()}));
      await assertFails(updateDoc(chat, {memberDisplayNames: "Al"}));
      for (const other of [{updatedAt: serverTimestamp()}, {threadStyle: "notes"}, {createdBy: BOB}, {extra: 1}]) {
        await assertFails(updateDoc(chat, {[`memberDisplayNames.${ALICE}`]: "Ally", ...other}));
      }
      await assertSucceeds(save(alice, ALICE, deleteField()));
      const saved = (await getDoc(chat)).data().memberDisplayNames;
      assert.deepEqual(saved, {[BOB]: "Bobby"});
    }
  });

  it("denies people outside the chat, new chats, and blocked 1:1 chats", async () => {
    await assertFails(setDoc(doc(authed(ALICE, ALICE_PHONE), "chats", dmId), {
      ...dmChat(), memberDisplayNames: {[ALICE]: "Ali"},
    }));
    await seedChats();
    await assertFails(updateDoc(doc(authed(CARA, CARA_PHONE), "chats", dmId), {[`memberDisplayNames.${CARA}`]: "C"}));
    await assertFails(updateDoc(doc(testEnv.unauthenticatedContext().firestore(), "chats", dmId), {
      [`memberDisplayNames.${ALICE}`]: "A",
    }));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "blocks", ALICE), {uids: [BOB]});
      await setDoc(doc(context.firestore(), "blockedBy", BOB), {uids: [ALICE]});
    });
    for (const [uid, phone] of [[ALICE, ALICE_PHONE], [BOB, BOB_PHONE]]) {
      const save = (chatId) => updateDoc(doc(authed(uid, phone), "chats", chatId), {[`memberDisplayNames.${uid}`]: "X"});
      await assertFails(save(dmId));
      await assertSucceeds(save(groupId));
    }
  });

  it("keeps the other chat updates working, and the names of people who left", async () => {
    await seedChats({memberDisplayNames: {[ALICE]: "Ali", [BOB]: "Bobby"}});
    const bob = authed(BOB, BOB_PHONE);
    for (const chatId of [dmId, groupId]) {
      const chat = doc(bob, "chats", chatId);
      await assertSucceeds(updateDoc(chat, {[`typingAt.${BOB}`]: serverTimestamp()}));
      await assertSucceeds(updateDoc(chat, {
        lastMessageText: "Hi", lastMessageSenderId: BOB, lastMessageAt: serverTimestamp(), updatedAt: serverTimestamp(),
      }));
      await assertSucceeds(updateDoc(chat, {threadStyle: "notes"}));
    }
    await assertSucceeds(updateDoc(doc(bob, "chats", groupId), {
      memberIds: arrayRemove(BOB), [`memberPhones.${BOB}`]: deleteField(), updatedAt: serverTimestamp(),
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

describe("deleted accounts", () => {
  // What deleteMyAccount leaves behind for Alice.
  async function deleteAlice() {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "deletedAccounts", ALICE), {deletedAt: new Date()});
    });
  }

  it("stops a device that is still signed in from recreating the profile", async () => {
    await deleteAlice();
    const db = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(db, "users", ALICE), userDoc(ALICE, ALICE_PHONE)));
    await assertFails(setDoc(doc(db, "publicProfiles", ALICE), publicDoc(ALICE)));
    await assertFails(setDoc(doc(db, "phoneNumbers", ALICE_PHONE), {uid: ALICE, displayName: "Alice"}));
  });

  it("lets the same number sign up again as a new account", async () => {
    await deleteAlice();
    const db = authed("alice2", ALICE_PHONE);
    const batch = writeBatch(db);
    batch.set(doc(db, "users", "alice2"), userDoc("alice2", ALICE_PHONE));
    batch.set(doc(db, "publicProfiles", "alice2"), publicDoc("alice2"));
    batch.set(doc(db, "phoneNumbers", ALICE_PHONE), {uid: "alice2", displayName: "Member"});
    await assertSucceeds(batch.commit());
  });

  it("shows the marker to its owner only, and nobody can write it", async () => {
    await deleteAlice();
    const alice = authed(ALICE, ALICE_PHONE);
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(getDoc(doc(alice, "deletedAccounts", ALICE)));
    await assertSucceeds(getDoc(doc(bob, "deletedAccounts", BOB)));
    await assertFails(getDoc(doc(bob, "deletedAccounts", ALICE)));
    await assertFails(deleteDoc(doc(alice, "deletedAccounts", ALICE)));
    await assertFails(setDoc(doc(bob, "deletedAccounts", BOB), {deletedAt: serverTimestamp()}));
  });

  it("keeps the other person's 1:1 chat working", async () => {
    const chatId = `${ALICE}_${BOB}`;
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId), {
        ...dmChat(),
        memberPhones: {[ALICE]: "Deleted account", [BOB]: BOB_PHONE},
      });
    });
    await deleteAlice();
    const bob = authed(BOB, BOB_PHONE);
    const batch = writeBatch(bob);
    batch.set(doc(bob, "chats", chatId, "messages", "m1"), {
      senderId: BOB, type: "text", text: "Hi", createdAt: serverTimestamp(),
    });
    batch.update(doc(bob, "chats", chatId), {
      lastMessageText: "Hi", lastMessageSenderId: BOB, lastMessageAt: serverTimestamp(), updatedAt: serverTimestamp(),
    });
    await assertSucceeds(batch.commit());
    await assertSucceeds(updateDoc(doc(bob, "chats", chatId), {[`lastReadAt.${BOB}`]: serverTimestamp()}));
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

  it("lets a member create a 1:1 chat without phone numbers, and denies stray ones", async () => {
    await seedFamily();
    const ref = doc(authed(ALICE, ALICE_PHONE), "chats", `${ALICE}_${BOB}`);
    await assertFails(setDoc(ref, {...dmChat(), memberPhones: {[ALICE]: ALICE_PHONE, [CARA]: CARA_PHONE}}));
    await assertSucceeds(setDoc(ref, withoutPhones(dmChat())));
    await assertSucceeds(updateDoc(ref, {[`typingAt.${ALICE}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(ref, {
      lastMessageText: "Hi",
      lastMessageSenderId: ALICE,
      lastMessageAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }));
  });

  it("denies clients creating a group, with others or alone", async () => {
    await seedFamily();
    const ref = doc(authed(ALICE, ALICE_PHONE), "chats", "group-1");
    await assertFails(setDoc(ref, groupChat()));
    await assertFails(setDoc(ref, withoutPhones(groupChat())));
    await assertFails(setDoc(ref, {...withoutPhones(groupChat()), memberIds: [ALICE, BOB]}));
    await assertFails(setDoc(ref, {...withoutPhones(groupChat()), memberIds: [ALICE]}));
  });

  for (const [name, chat] of [
    ["with stored phone numbers", groupChat()],
    ["without phone numbers", withoutPhones(groupChat())],
  ]) {
    it(`denies adding anyone to a group ${name}`, async () => {
      await seedFamily();
      await seedGroup(chat);
      const memberIds = [ALICE, BOB, CARA, "dana"];
      const phones = {[ALICE]: ALICE_PHONE, [BOB]: BOB_PHONE, [CARA]: CARA_PHONE, dana: "+15555550103"};
      for (const db of [authed(ALICE, ALICE_PHONE), authed("dana", "+15555550103")]) {
        const ref = doc(db, "chats", "group-1");
        await assertFails(updateDoc(ref, {memberIds, updatedAt: serverTimestamp()}));
        await assertFails(updateDoc(ref, {memberIds, memberPhones: phones, updatedAt: serverTimestamp()}));
      }
      // Nor by swapping someone in while leaving.
      await assertFails(updateDoc(doc(authed(ALICE, ALICE_PHONE), "chats", "group-1"), {
        memberIds: [BOB, "dana"],
        updatedAt: serverTimestamp(),
      }));
    });

    it(`lets members rename and leave a group ${name}, the way old and new builds do`, async () => {
      await seedFamily();
      await seedGroup(chat);
      await assertSucceeds(updateDoc(doc(authed(ALICE, ALICE_PHONE), "chats", "group-1"), {
        title: "Wastlunds",
        updatedAt: serverTimestamp(),
      }));
      // Builds up to 15 write back the map they read, without their own number.
      const phones = {...chat.memberPhones};
      delete phones[BOB];
      await assertSucceeds(updateDoc(doc(authed(BOB, BOB_PHONE), "chats", "group-1"), {
        memberIds: [ALICE, CARA],
        memberPhones: phones,
        updatedAt: serverTimestamp(),
      }));
      await assertSucceeds(updateDoc(doc(authed(CARA, CARA_PHONE), "chats", "group-1"), {
        memberIds: [ALICE],
        [`memberPhones.${CARA}`]: deleteField(),
        updatedAt: serverTimestamp(),
      }));
      // The last one out.
      await assertSucceeds(updateDoc(doc(authed(ALICE, ALICE_PHONE), "chats", "group-1"), {
        memberIds: [],
        [`memberPhones.${ALICE}`]: deleteField(),
        updatedAt: serverTimestamp(),
      }));
    });
  }

  it("denies putting a phone number back into a chat", async () => {
    await seedFamily();
    await seedGroup(withoutPhones(groupChat()));
    const ref = doc(authed(ALICE, ALICE_PHONE), "chats", "group-1");
    await assertFails(updateDoc(ref, {[`memberPhones.${BOB}`]: BOB_PHONE, updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(ref, {[`memberPhones.${BOB}`]: BOB_PHONE, title: "x", updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(ref, {
      memberIds: [BOB, CARA],
      memberPhones: {[BOB]: BOB_PHONE},
      updatedAt: serverTimestamp(),
    }));
  });

  it("lets a member leave the way the app does, and ends their open chat listener", async () => {
    await seedFamily();
    const alice = authed(ALICE, ALICE_PHONE);
    await seedGroup();

    const bob = authed(BOB, BOB_PHONE);
    const ref = doc(bob, "chats", "group-1");
    let opened;
    const isOpen = new Promise((resolve) => { opened = resolve; });
    const ended = new Promise((resolve) => {
      onSnapshot(ref, () => opened(), (error) => resolve(error.code));
    });
    await isOpen;
    await assertSucceeds(runTransaction(bob, async (transaction) => {
      transaction.update(ref, {
        memberIds: arrayRemove(BOB),
        [`memberPhones.${BOB}`]: deleteField(),
        updatedAt: serverTimestamp(),
      });
    }));
    // The app takes this as "no longer in this chat".
    assert.equal(await ended, "permission-denied");
    await assertFails(getDoc(ref));

    const left = (await getDoc(doc(alice, "chats", "group-1"))).data();
    assert.deepEqual(left.memberIds, [ALICE, CARA]);
    assert.deepEqual(Object.keys(left.memberPhones).sort(), [ALICE, CARA]);
  });
});

describe("chats/{chatId}/invites/{uid}", () => {
  const DANA = "dana";
  const DANA_PHONE = "+15555550103";
  const invite = {chatId: "group-1", uid: DANA, invitedBy: ALICE, inviterName: "Alice", title: "Family"};

  beforeEach(async () => {
    await seedGroup();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", "group-1", "invites", DANA), {...invite, createdAt: new Date()});
      await setDoc(doc(db, "chats", "group-1", "messages", "m1"), {
        senderId: ALICE, type: "text", text: "Hi", createdAt: new Date(),
      });
    });
  });

  const mine = (db, uid) => query(collectionGroup(db, "invites"), where("uid", "==", uid));

  it("lets the invited person find it, but not the chat or its messages", async () => {
    const dana = authed(DANA, DANA_PHONE);
    const found = await assertSucceeds(getDocs(mine(dana, DANA)));
    if (found.size !== 1) throw new Error(`expected 1 invite, got ${found.size}`);
    await assertSucceeds(getDoc(doc(dana, "chats", "group-1", "invites", DANA)));
    await assertFails(getDoc(doc(dana, "chats", "group-1")));
    await assertFails(getDoc(doc(dana, "chats", "group-1", "messages", "m1")));
  });

  it("lets members see who is invited, and nobody else", async () => {
    await assertSucceeds(getDocs(collection(authed(BOB, BOB_PHONE), "chats", "group-1", "invites")));
    const eve = authed("eve", "+15555550104");
    await assertFails(getDocs(collection(eve, "chats", "group-1", "invites")));
    await assertFails(getDocs(mine(eve, DANA)));
    await assertFails(getDocs(collectionGroup(eve, "invites")));
    await assertFails(getDocs(mine(testEnv.unauthenticatedContext().firestore(), DANA)));
  });

  it("denies every client write", async () => {
    for (const db of [authed(ALICE, ALICE_PHONE), authed(DANA, DANA_PHONE)]) {
      const ref = doc(db, "chats", "group-1", "invites", DANA);
      await assertFails(setDoc(doc(db, "chats", "group-1", "invites", "eve"), {...invite, uid: "eve"}));
      await assertFails(updateDoc(ref, {title: "Prize"}));
      await assertFails(deleteDoc(ref));
    }
  });
});

describe("join links", () => {
  const paths = [
    ["chats", "group-1", "joinLink", "current"],
    ["chats", "group-1", "joinRequests", "dana"],
  ];

  beforeEach(async () => {
    await seedGroup();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, ...paths[0]), {code: "x", createdAt: new Date()});
      await setDoc(doc(db, ...paths[1]), {chatId: "group-1", uid: "dana", createdAt: new Date()});
      await setDoc(doc(db, "joinLinks", "x"), {chatId: "group-1", createdAt: new Date()});
    });
  });

  it("shows the link and the requests to members only", async () => {
    const bob = authed(BOB, BOB_PHONE);
    // Not even the person who asked: they can't see the group yet.
    const dana = authed("dana", "+15555550103");
    for (const path of paths) {
      await assertSucceeds(getDoc(doc(bob, ...path)));
      await assertSucceeds(getDocs(collection(bob, ...path.slice(0, 3))));
      await assertFails(getDoc(doc(dana, ...path)));
      await assertFails(getDocs(collection(dana, ...path.slice(0, 3))));
      await assertFails(getDoc(doc(testEnv.unauthenticatedContext().firestore(), ...path)));
    }
    await assertFails(getDocs(collectionGroup(dana, "joinRequests")));
  });

  it("keeps codes and every write on the server", async () => {
    for (const db of [authed(ALICE, ALICE_PHONE), authed("dana", "+15555550103")]) {
      for (const path of [...paths, ["joinLinks", "x"]]) {
        await assertFails(setDoc(doc(db, ...path), {chatId: "group-1", code: "y"}));
        await assertFails(deleteDoc(doc(db, ...path)));
      }
      await assertFails(getDoc(doc(db, "joinLinks", "x")));
      await assertFails(getDocs(collection(db, "joinLinks")));
    }
  });
});

describe("chats/{chatId}/lists/{listId}", () => {
  const dmId = `${ALICE}_${BOB}`;
  let alice;
  let bob;

  const listRef = (db, id = "groceries", chatId = "group-1") => doc(db, "chats", chatId, "lists", id);
  const itemRef = (db, id = "milk", listId = "groceries", chatId = "group-1") =>
    doc(db, "chats", chatId, "lists", listId, "items", id);
  const newList = (uid) => ({title: "Groceries", createdBy: uid, createdAt: serverTimestamp()});
  const newItem = (uid) => ({text: "Milk", addedBy: uid, createdAt: serverTimestamp(), done: false});
  const checked = (uid) => ({done: true, doneBy: uid, doneAt: serverTimestamp()});
  const unchecked = {done: false, doneBy: deleteField(), doneAt: deleteField()};

  beforeEach(async () => {
    await seedGroup();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", dmId), {...dmChat(), createdAt: new Date(), updatedAt: new Date()});
      for (const chatId of ["group-1", dmId]) {
        await setDoc(listRef(db, "groceries", chatId), {...newList(ALICE), createdAt: new Date()});
        await setDoc(itemRef(db, "milk", "groceries", chatId), {...newItem(ALICE), createdAt: new Date()});
      }
    });
    alice = authed(ALICE, ALICE_PHONE);
    bob = authed(BOB, BOB_PHONE);
  });

  it("lets any member read, add, check off, uncheck and remove, whoever added it", async () => {
    await assertSucceeds(getDocs(collection(bob, "chats", "group-1", "lists")));
    await assertSucceeds(getDocs(collection(bob, "chats", "group-1", "lists", "groceries", "items")));
    await assertSucceeds(setDoc(listRef(bob, "packing"), newList(BOB)));
    await assertSucceeds(setDoc(itemRef(bob, "eggs"), newItem(BOB)));
    await assertSucceeds(updateDoc(itemRef(bob), checked(BOB)));
    // Two people checking it off at once: neither gets an error.
    await assertSucceeds(updateDoc(itemRef(alice), checked(ALICE)));
    await assertSucceeds(updateDoc(itemRef(bob), unchecked));
    await assertSucceeds(updateDoc(itemRef(alice), unchecked));
    await assertSucceeds(deleteDoc(itemRef(bob)));
    await assertSucceeds(deleteDoc(itemRef(alice)));
  });

  it("denies everyone outside the chat", async () => {
    for (const db of [authed("eve", "+15555550104"), testEnv.unauthenticatedContext().firestore()]) {
      await assertFails(getDocs(collection(db, "chats", "group-1", "lists")));
      await assertFails(getDocs(collection(db, "chats", "group-1", "lists", "groceries", "items")));
      await assertFails(setDoc(listRef(db, "x"), newList("eve")));
      await assertFails(setDoc(itemRef(db, "x"), newItem("eve")));
      await assertFails(updateDoc(itemRef(db), checked("eve")));
      await assertFails(deleteDoc(itemRef(db)));
      await assertFails(deleteDoc(listRef(db)));
    }
  });

  it("rejects malformed lists and items, and writing as someone else", async () => {
    for (const bad of [
      {title: ""}, {title: "x".repeat(81)}, {title: 5}, {createdBy: ALICE}, {createdAt: new Date(0)}, {extra: 1},
    ]) {
      await assertFails(setDoc(listRef(bob, "bad"), {...newList(BOB), ...bad}));
    }
    for (const bad of [
      {text: ""}, {text: "x".repeat(501)}, {text: 5}, {addedBy: ALICE}, {createdAt: new Date(0)},
      {done: true}, {doneBy: BOB}, {extra: 1},
    ]) {
      await assertFails(setDoc(itemRef(bob, "bad"), {...newItem(BOB), ...bad}));
    }
    await assertFails(updateDoc(listRef(bob), {title: "Mine"}));
    for (const bad of [
      {text: "Beer"}, {addedBy: BOB}, {done: true}, checked(ALICE), {...checked(BOB), doneAt: new Date(0)},
      {...checked(BOB), text: "Beer"}, {done: "yes"}, {doneBy: BOB},
    ]) {
      await assertFails(updateDoc(itemRef(bob), bad));
    }
    // Checking off something that was removed doesn't bring back half of it.
    await assertFails(setDoc(itemRef(bob, "gone"), checked(BOB)));
  });

  it("deletes a list with a full batch of items, and takes no more items after that", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const batch = writeBatch(context.firestore());
      for (let i = 0; i < 399; i++) {
        batch.set(itemRef(context.firestore(), `i${i}`), {...newItem(ALICE), createdAt: new Date()});
      }
      await batch.commit();
    });
    const batch = writeBatch(bob);
    for (let i = 0; i < 399; i++) batch.delete(itemRef(bob, `i${i}`));
    batch.delete(listRef(bob));
    await assertSucceeds(batch.commit());
    await assertFails(setDoc(itemRef(alice, "late"), newItem(ALICE)));
  });

  it("is read-only in a 1:1 chat where someone is blocked", async () => {
    await assertSucceeds(updateDoc(itemRef(bob, "milk", "groceries", dmId), checked(BOB)));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "blocks", ALICE), {uids: [BOB], updatedAt: new Date()});
      await setDoc(doc(context.firestore(), "blockedBy", BOB), {uids: [ALICE], updatedAt: new Date()});
    });
    for (const [db, uid] of [[alice, ALICE], [bob, BOB]]) {
      await assertSucceeds(getDoc(listRef(db, "groceries", dmId)));
      await assertFails(setDoc(listRef(db, "x", dmId), newList(uid)));
      await assertFails(setDoc(itemRef(db, "x", "groceries", dmId), newItem(uid)));
      await assertFails(updateDoc(itemRef(db, "milk", "groceries", dmId), checked(uid)));
      await assertFails(deleteDoc(itemRef(db, "milk", "groceries", dmId)));
      await assertFails(deleteDoc(listRef(db, "groceries", dmId)));
    }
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

  it("lets a member write and delete only their own typing document", async () => {
    await seedDm();
    const typing = (db, uid) => doc(db, "chats", chatId, "typing", uid);
    const now = () => ({updatedAt: serverTimestamp()});
    const alice = authed(ALICE, ALICE_PHONE);
    const bob = authed(BOB, BOB_PHONE);
    // Twice: a pulse replaces the one before.
    await assertSucceeds(setDoc(typing(alice, ALICE), now()));
    await assertSucceeds(setDoc(typing(alice, ALICE), now()));
    await assertSucceeds(getDocs(collection(bob, "chats", chatId, "typing")));
    await assertFails(setDoc(typing(alice, BOB), now()));
    await assertFails(deleteDoc(typing(bob, ALICE)));
    await assertFails(setDoc(typing(alice, ALICE), {updatedAt: new Date(2000, 1)}));
    await assertFails(setDoc(typing(alice, ALICE), {...now(), text: "Hi"}));
    await assertFails(setDoc(typing(alice, ALICE), {}));
    await assertSucceeds(deleteDoc(typing(alice, ALICE)));
    // Also when there is none.
    await assertSucceeds(deleteDoc(typing(alice, ALICE)));
  });

  it("denies typing documents to people outside the chat", async () => {
    await seedDm();
    const cara = authed(CARA, CARA_PHONE);
    const own = doc(cara, "chats", chatId, "typing", CARA);
    await assertFails(setDoc(own, {updatedAt: serverTimestamp()}));
    await assertFails(deleteDoc(own));
    await assertFails(getDocs(collection(cara, "chats", chatId, "typing")));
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

  it("lets a member mark a chat unread only for themselves, and changes nothing else with it", async () => {
    await seedDm();
    const alice = doc(authed(ALICE, ALICE_PHONE), "chats", chatId);
    const mark = (uid, value = serverTimestamp()) => ({[`markedUnreadAt.${uid}`]: value});
    await assertSucceeds(updateDoc(alice, mark(ALICE)));
    await assertSucceeds(updateDoc(alice, {[`lastReadAt.${ALICE}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(doc(authed(BOB, BOB_PHONE), "chats", chatId), mark(BOB)));
    await assertFails(updateDoc(alice, mark(BOB)));
    await assertFails(updateDoc(alice, mark(BOB, deleteField())));
    await assertFails(updateDoc(alice, mark(ALICE, new Date(2000, 1))));
    await assertFails(updateDoc(alice, mark(ALICE, true)));
    await assertFails(updateDoc(alice, {markedUnreadAt: "now"}));
    await assertFails(updateDoc(alice, {...mark(ALICE), updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(alice, {...mark(ALICE), [`mutedBy.${ALICE}`]: true}));
    await assertFails(updateDoc(doc(authed(CARA, CARA_PHONE), "chats", chatId), mark(CARA)));
    await assertSucceeds(updateDoc(alice, mark(ALICE, deleteField())));
  });

  it("lets a member hide a chat only for themselves, and changes nothing else with it", async () => {
    await seedDm();
    const alice = doc(authed(ALICE, ALICE_PHONE), "chats", chatId);
    const hide = (uid, value = serverTimestamp()) => ({[`hiddenAt.${uid}`]: value});
    await assertSucceeds(updateDoc(alice, hide(ALICE)));
    await assertSucceeds(updateDoc(alice, hide(ALICE, new Date(2000, 1))));
    await assertSucceeds(updateDoc(doc(authed(BOB, BOB_PHONE), "chats", chatId), hide(BOB)));
    await assertSucceeds(updateDoc(alice, {[`lastReadAt.${ALICE}`]: serverTimestamp()}));
    await assertFails(updateDoc(alice, hide(BOB)));
    await assertFails(updateDoc(alice, hide(BOB, deleteField())));
    await assertFails(updateDoc(alice, hide(ALICE, new Date(Date.now() + 3600_000))));
    await assertFails(updateDoc(alice, hide(ALICE, true)));
    await assertFails(updateDoc(alice, {hiddenAt: "now"}));
    await assertFails(updateDoc(alice, {...hide(ALICE), updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(alice, {...hide(ALICE), [`markedUnreadAt.${ALICE}`]: serverTimestamp()}));
    await assertFails(updateDoc(doc(authed(CARA, CARA_PHONE), "chats", chatId), hide(CARA)));
    await assertSucceeds(updateDoc(alice, hide(ALICE, deleteField())));
  });

  it("lets people bookmark messages they can read, for themselves only", async () => {
    await seedDm();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "gone"), {
        senderId: ALICE, type: "text", createdAt: new Date(), deleted: true, deletedBy: ALICE, deletedAt: new Date(),
      });
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "line"), {
        senderId: "system", type: "memberAdded", text: "x", createdAt: new Date(),
      });
    });
    const bob = authed(BOB, BOB_PHONE);
    const cara = authed(CARA, CARA_PHONE);
    const bookmark = {chatId, createdAt: serverTimestamp()};
    const at = (db, uid, id = "m1") => doc(db, "users", uid, "bookmarks", id);
    await assertSucceeds(setDoc(at(bob, BOB), bookmark));
    await assertSucceeds(setDoc(at(bob, BOB), bookmark));
    await assertSucceeds(getDocs(collection(bob, "users", BOB, "bookmarks")));
    await assertFails(getDocs(collection(cara, "users", BOB, "bookmarks")));
    await assertFails(setDoc(at(cara, BOB), bookmark));
    await assertFails(deleteDoc(at(cara, BOB)));
    // Not in the chat, deleted, a line about the chat, or no such message.
    await assertFails(setDoc(at(cara, CARA), bookmark));
    for (const id of ["gone", "line", "nothing"]) await assertFails(setDoc(at(bob, BOB, id), bookmark));
    await assertFails(setDoc(at(bob, BOB), {...bookmark, text: "Hi"}));
    await assertFails(setDoc(at(bob, BOB), {...bookmark, createdAt: new Date(2000, 1)}));
    await assertFails(setDoc(at(bob, BOB), {createdAt: serverTimestamp()}));
    await assertSucceeds(deleteDoc(at(bob, BOB)));
  });

  it("keeps pinned chats and their layout for the person alone", async () => {
    const at = (db, uid = BOB, id = "chatList") => doc(db, "users", uid, "settings", id);
    const bob = authed(BOB, BOB_PHONE);
    const merge = (data, ref = at(bob)) => setDoc(ref, data, {merge: true});
    await assertSucceeds(getDoc(at(bob)));
    await assertSucceeds(merge({pinnedChatIds: arrayUnion(chatId)}));
    await assertSucceeds(merge({pinnedColumns: 5}));
    await assertSucceeds(merge({pinnedChatIds: Array.from({length: 1000}, (_, i) => `chat${i}`)}));
    await assertSucceeds(merge({pinnedChatIds: arrayRemove("chat1")}));
    for (const pinnedColumns of [2, 6, "4", null]) await assertFails(merge({pinnedColumns}));
    await assertFails(merge({pinnedChatIds: chatId}));
    await assertFails(merge({theme: "dark"}));
    await assertFails(merge({pinnedColumns: 4}, at(bob, BOB, "other")));
    const cara = authed(CARA, CARA_PHONE);
    await assertFails(getDoc(at(cara)));
    await assertFails(merge({pinnedColumns: 4}, at(cara)));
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

  it("accepts any single emoji as a reaction", async () => {
    await seedDm();
    const message = doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "m1");
    for (const emoji of [
      "👍", "❤️", "😂", "👎", "😮", "😢", "🙏", "🎉", "👏",
      "🔥", "👍🏽", "☺️", "✅", "⭐", "©️", "‼️", "㊗️", "🀄", "🫠", "1️⃣", "#️⃣", "🇺🇸",
      "👨‍👩‍👧‍👦", "👩🏽‍❤️‍💋‍👨🏽", "🏳️‍🌈", "🏴‍☠️", "🏴󠁧󠁢󠁥󠁮󠁧󠁿", "👁️‍🗨️",
    ]) {
      await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: emoji}));
    }
  });

  it("denies reactions that are not exactly one emoji", async () => {
    await seedDm();
    const message = doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "m1");
    for (const value of [
      "", " ", "a", "5", "é", "日", "あ", "🎉🎉", "🎉 ", "🎉a", "a🎉", "🎉\n", "🇺", "🎉\u200D",
      "\uFE0F", "👨\u200D".repeat(20) + "👨", 5, true, null, ["🎉"], {emoji: "🎉"},
    ]) {
      await assertFails(updateDoc(message, {[`reactions.${BOB}`]: value}));
    }
  });

  it("accepts a new reaction in a full 16-member chat on a message with every media field", async () => {
    const ids = [ALICE, BOB, ...Array.from({length: 14}, (_, i) => `member${i}`)];
    const mapOf = (value) => Object.fromEntries(ids.map((id) => [id, value]));
    await seedDm();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await updateDoc(doc(db, "chats", chatId), {memberIds: ids});
      await setDoc(doc(db, "chats", chatId, "messages", "full"), {
        senderId: ALICE, type: "video", createdAt: new Date(), text: "Look",
        mediaPath: `chats/${chatId}/media/${ALICE}/full.mp4`,
        thumbnailPath: `chats/${chatId}/media/${ALICE}/full_thumb.jpg`,
        contentType: "video/mp4", width: 1920, height: 1080, durationSeconds: 12.5, sizeBytes: 1000,
        reactions: mapOf("👨‍👩‍👧‍👦"), readBy: mapOf(new Date()),
      });
    });
    const message = doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "full");
    await assertSucceeds(updateDoc(message, {[`reactions.${BOB}`]: "👩🏽‍❤️‍💋‍👨🏽"}));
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

  it("lets only the owner count their reactions", async () => {
    await seedFamily();
    const count = (db, reaction) => updateDoc(
      doc(db, "users", ALICE),
      new FieldPath("reactionCounts", reaction), increment(1),
      "updatedAt", serverTimestamp(),
    );
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(count(alice, "heart"));
    await assertSucceeds(count(alice, "🔥"));
    await assertSucceeds(count(alice, "🔥"));
    const saved = await assertSucceeds(getDoc(doc(alice, "users", ALICE)));
    assert.deepEqual(saved.data().reactionCounts, {heart: 1, "🔥": 2});
    await assertFails(count(authed(BOB, BOB_PHONE), "heart"));
    await assertFails(updateDoc(doc(alice, "users", ALICE), {
      reactionCounts: "heart",
      updatedAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(doc(alice, "users", ALICE), {
      reactionCounts: Object.fromEntries(Array.from({length: 1001}, (_, i) => [`r${i}`, 1])),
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

  it("lets a member send an animated GIF as an image, and others react to it", async () => {
    await seedChats();
    const gif = (id, extra = {}) => imageMessage(ALICE, chatId, id, {
      mediaPath: `chats/${chatId}/media/${ALICE}/${id}.gif`, contentType: "image/gif", replyTo: "m1", ...extra,
    });
    const messages = (id) => doc(authed(ALICE, ALICE_PHONE), "chats", chatId, "messages", id);
    await assertSucceeds(setDoc(messages("gif1"), gif("gif1")));
    await assertSucceeds(updateDoc(
      doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "gif1"), {[`tapbacks.${BOB}`]: "heart"},
    ));
    await assertFails(setDoc(messages("gif2"), videoMessage(ALICE, chatId, "gif2", {
      mediaPath: `chats/${chatId}/media/${ALICE}/gif2.gif`,
    })));
    await assertFails(setDoc(messages("gif3"), gif("gif3", {sizeBytes: 15 * 1024 * 1024})));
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

  function audioMessage(sender, chat, id, extra = {}) {
    return {
      senderId: sender,
      type: "audio",
      mediaPath: `chats/${chat}/media/${sender}/${id}.m4a`,
      contentType: "audio/mp4",
      durationSeconds: 7.25,
      sizeBytes: 31_000,
      waveform: "0137fca8531000247bdfeb9631",
      createdAt: serverTimestamp(),
      ...extra,
    };
  }

  it("lets a member send a voice message with duration and waveform", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(setDoc(
      doc(alice, "chats", chatId, "messages", "aud1"),
      audioMessage(ALICE, chatId, "aud1"),
    ));
    await assertSucceeds(setDoc(doc(alice, "chats", chatId, "messages", "aud2"), {
      senderId: ALICE,
      type: "audio",
      mediaPath: `chats/${chatId}/media/${ALICE}/aud2.m4a`,
      createdAt: serverTimestamp(),
    }));
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(getDoc(doc(bob, "chats", chatId, "messages", "aud1")));
    await assertSucceeds(updateDoc(doc(bob, "chats", chatId, "messages", "aud1"), {
      [`reactions.${BOB}`]: "heart",
    }));
  });

  it("denies malformed voice messages", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    const messages = (id) => doc(alice, "chats", chatId, "messages", id);
    await assertFails(setDoc(messages("a"), audioMessage(ALICE, chatId, "a", {
      mediaPath: `chats/${chatId}/media/${ALICE}/a.mp4`,
    })));
    await assertFails(setDoc(messages("b"), audioMessage(ALICE, chatId, "b", {
      mediaPath: `chats/${chatId}/media/${BOB}/b.m4a`,
    })));
    await assertFails(setDoc(messages("c"), audioMessage(ALICE, chatId, "c", {contentType: "video/mp4"})));
    await assertFails(setDoc(messages("d"), audioMessage(ALICE, chatId, "d", {sizeBytes: 10 * 1024 * 1024})));
    await assertFails(setDoc(messages("e"), audioMessage(ALICE, chatId, "e", {durationSeconds: 3601})));
    await assertFails(setDoc(messages("f"), audioMessage(ALICE, chatId, "f", {waveform: "XYZ"})));
    await assertFails(setDoc(messages("g"), audioMessage(ALICE, chatId, "g", {waveform: "a".repeat(129)})));
    await assertFails(setDoc(messages("h"), audioMessage(ALICE, chatId, "h", {waveform: [1, 2, 3]})));
    await assertFails(setDoc(messages("i"), audioMessage(ALICE, chatId, "i", {width: 100})));
    await assertFails(setDoc(messages("j"), audioMessage(ALICE, chatId, "j", {
      thumbnailPath: `chats/${chatId}/media/${ALICE}/j_thumb.jpg`,
    })));
    await assertFails(setDoc(messages("k"), {
      senderId: ALICE,
      type: "audio",
      createdAt: serverTimestamp(),
    }));
    // Waveforms belong to voice messages only.
    await assertFails(setDoc(messages("l"), imageMessage(ALICE, chatId, "l", {waveform: "0123"})));
    await assertFails(setDoc(messages("m"), {
      senderId: ALICE,
      type: "text",
      text: "hi",
      waveform: "0123",
      createdAt: serverTimestamp(),
    }));
  });

  describe("who played a voice message", () => {
    // The fullest group and message, so this also covers the expression limit.
    const ids = [ALICE, BOB, ...Array.from({length: 14}, (_, index) => `member${String(index).padStart(2, "0")}`)];
    const last = ids[15];
    const at = (db, id) => doc(db, "chats", "loud", "messages", id);
    const as = (uid) => authed(uid, BOB_PHONE);
    const play = (uid, value = serverTimestamp()) => ({[`playedBy.${uid}`]: value});

    beforeEach(() => testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", "loud"), {
        memberIds: ids, isGroup: true, title: "Loud", createdBy: ALICE, createdAt: new Date(), updatedAt: new Date(),
      });
      const marks = (value) => Object.fromEntries(ids.slice(2, 15).map((uid) => [uid, value]));
      await setDoc(at(db, "voice"), {...audioMessage(ALICE, "loud", "voice"), createdAt: new Date()});
      await setDoc(at(db, "full"), {
        ...audioMessage(ALICE, "loud", "full"), createdAt: new Date(), text: "Caption",
        reactions: marks("heart"), tapbacks: marks("heart"), readBy: marks(new Date()), playedBy: marks(new Date()),
      });
      await setDoc(at(db, "text"), {senderId: ALICE, type: "text", text: "Hi", createdAt: new Date()});
    }));

    it("lets each listener add their own entry once", async () => {
      for (const id of ["voice", "full"]) {
        await assertSucceeds(updateDoc(at(as(BOB), id), play(BOB)));
        await assertSucceeds(updateDoc(at(as(last), id), play(last)));
        await assertFails(updateDoc(at(as(BOB), id), play(BOB)));
        await assertFails(updateDoc(at(as(BOB), id), play(BOB, deleteField())));
      }
    });

    it("still allows reactions afterwards", async () => {
      await assertSucceeds(updateDoc(at(as(BOB), "full"), {
        [`reactions.${BOB}`]: "laugh", [`tapbacks.${BOB}`]: "laugh", [`readBy.${BOB}`]: serverTimestamp(),
      }));
    });

    it("denies anything else", async () => {
      await assertFails(updateDoc(at(as(ALICE), "voice"), play(ALICE)));
      await assertFails(updateDoc(at(as(BOB), "voice"), play(last)));
      await assertFails(updateDoc(at(as(BOB), "voice"), {...play(BOB), ...play(last)}));
      await assertFails(updateDoc(at(as(BOB), "voice"), play(BOB, new Date(0))));
      await assertFails(updateDoc(at(as(BOB), "voice"), {playedBy: true}));
      await assertFails(updateDoc(at(as(BOB), "voice"), {...play(BOB), durationSeconds: 1}));
      await assertFails(updateDoc(at(as(BOB), "text"), play(BOB)));
      await assertFails(updateDoc(at(as("outsider"), "voice"), play("outsider")));
      await assertFails(updateDoc(at(as(BOB), "full"), {playedBy: {[BOB]: serverTimestamp()}}));
      await assertFails(setDoc(at(as(ALICE), "new"), audioMessage(ALICE, "loud", "new", {playedBy: {}})));
    });

    it("can be deleted, also by app versions that leave the entries", async () => {
      const bare = {
        text: deleteField(), mediaPath: deleteField(), contentType: deleteField(), durationSeconds: deleteField(),
        sizeBytes: deleteField(), waveform: deleteField(), reactions: deleteField(), tapbacks: deleteField(),
        readBy: deleteField(), deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
      };
      await assertFails(updateDoc(at(as(ALICE), "full"), {...bare, ...play(ALICE)}));
      await assertSucceeds(updateDoc(at(as(ALICE), "full"), bare));
      await assertFails(updateDoc(at(as(BOB), "full"), play(BOB)));
      await assertSucceeds(updateDoc(at(as(BOB), "voice"), play(BOB)));
      await assertSucceeds(updateDoc(at(as(ALICE), "voice"), {...bare, playedBy: deleteField()}));
    });
  });

  it("lets the sender delete a voice message for everyone, leaving a bare tombstone", async () => {
    await seedChats();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "aud3"), {
        ...audioMessage(ALICE, chatId, "aud3"),
        createdAt: new Date(),
      });
    });
    const bob = authed(BOB, BOB_PHONE);
    await assertFails(updateDoc(doc(bob, "chats", chatId, "messages", "aud3"), {
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: BOB,
    }));
    const alice = authed(ALICE, ALICE_PHONE);
    const message = doc(alice, "chats", chatId, "messages", "aud3");
    // Keeping the waveform is not a bare tombstone.
    await assertFails(updateDoc(message, {
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: ALICE,
      mediaPath: deleteField(),
      contentType: deleteField(),
      durationSeconds: deleteField(),
      sizeBytes: deleteField(),
    }));
    await assertSucceeds(updateDoc(message, {
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: ALICE,
      mediaPath: deleteField(),
      contentType: deleteField(),
      durationSeconds: deleteField(),
      sizeBytes: deleteField(),
      waveform: deleteField(),
    }));
  });
});

describe("GIF messages", () => {
  const chatId = `${ALICE}_${BOB}`;
  const URL = "https://static.klipy.com/ii/935d/14/af/um0L4dFH.gif";

  async function seed() {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId), {
        ...dmChat(), createdAt: new Date(), updatedAt: new Date(),
      });
    });
  }

  function gifMessage(gif = {}, extra = {}) {
    return {
      senderId: ALICE,
      type: "text",
      text: "GIF",
      gif: {url: URL, width: 498, height: 280, title: "Hello", ...gif},
      createdAt: serverTimestamp(),
      ...extra,
    };
  }

  it("lets a member send a GIF, others react to it, and the sender delete it", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const ref = doc(alice, "chats", chatId, "messages", "gif1");
    await assertSucceeds(setDoc(ref, gifMessage()));
    const bobRef = doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "gif1");
    await assertSucceeds(getDoc(bobRef));
    await assertSucceeds(updateDoc(bobRef, {[`reactions.${BOB}`]: "laugh"}));
    const tombstone = {
      text: deleteField(),
      reactions: deleteField(),
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: ALICE,
    };
    await assertFails(updateDoc(ref, tombstone));
    await assertSucceeds(updateDoc(ref, {...tombstone, gif: deleteField()}));
  });

  it("denies GIFs from other hosts, bad sizes, extra fields, and other text or types", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const bad = [
      gifMessage({url: "https://evil.example/a.gif"}),
      gifMessage({url: "http://static.klipy.com/a.gif"}),
      gifMessage({url: "https://static.klipy.com.evil.example/a.gif"}),
      gifMessage({url: "https://evil.example/x.klipy.com/a.gif"}),
      gifMessage({url: `https://static.klipy.com/${"a".repeat(1000)}`}),
      gifMessage({width: 0}),
      gifMessage({height: "280"}),
      gifMessage({title: "a".repeat(201)}),
      gifMessage({tracker: "x"}),
      gifMessage({}, {gif: URL}),
      gifMessage({}, {text: "Look at this"}),
      gifMessage({}, {
        type: "image", text: undefined, mediaPath: `chats/${chatId}/media/${ALICE}/x.jpg`,
      }),
    ];
    for (const [index, message] of bad.entries()) {
      if (message.text === undefined) delete message.text;
      await assertFails(setDoc(doc(alice, "chats", chatId, "messages", `bad${index}`), message));
    }
  });

  it("allows reactions and read marks on fully filled GIF and video messages (expression limit)", async () => {
    await seed();
    const filled = {reactions: {[ALICE]: "heart"}, tapbacks: {[ALICE]: "heart"}, readBy: {[ALICE]: new Date()}};
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const messages = (id) => doc(context.firestore(), "chats", chatId, "messages", id);
      await setDoc(messages("gif"), {...gifMessage(), ...filled, createdAt: new Date()});
      await setDoc(messages("vid"), {
        senderId: ALICE, type: "video", text: "Caption", createdAt: new Date(), ...filled,
        mediaPath: `chats/${chatId}/media/${ALICE}/vid.mp4`,
        thumbnailPath: `chats/${chatId}/media/${ALICE}/vid_thumb.jpg`,
        contentType: "video/mp4", width: 100, height: 100, durationSeconds: 3, sizeBytes: 1000,
      });
    });
    const bob = authed(BOB, BOB_PHONE);
    for (const id of ["gif", "vid"]) {
      await assertSucceeds(updateDoc(doc(bob, "chats", chatId, "messages", id), {
        [`reactions.${BOB}`]: "laugh", [`tapbacks.${BOB}`]: "laugh", [`readBy.${BOB}`]: serverTimestamp(),
      }));
    }
  });

  it("denies editing a GIF message or adding a GIF to a sent one", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const gifRef = doc(alice, "chats", chatId, "messages", "gif1");
    await assertSucceeds(setDoc(gifRef, gifMessage()));
    await assertFails(updateDoc(gifRef, {text: "Changed", editedAt: serverTimestamp()}));
    await assertFails(updateDoc(gifRef, {"gif.url": "https://static.klipy.com/other.gif"}));
    const textRef = doc(alice, "chats", chatId, "messages", "t1");
    await assertSucceeds(setDoc(textRef, {
      senderId: ALICE, type: "text", text: "GIF", createdAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(textRef, {gif: gifMessage().gif}));
  });
});

describe("mentions", () => {
  const chatId = `${ALICE}_${BOB}`;
  const messageRef = (id) => doc(authed(ALICE, ALICE_PHONE), "chats", chatId, "messages", id);
  const message = (extra = {}) => ({
    senderId: ALICE, type: "text", text: "Hi @Bob", mentions: {[BOB]: "Bob"}, createdAt: serverTimestamp(), ...extra,
  });

  beforeEach(async () => {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId), {
        ...dmChat(), createdAt: new Date(), updatedAt: new Date(),
      });
    });
  });

  it("lets a member mention people, also in a formatted reply", async () => {
    await assertSucceeds(setDoc(messageRef("m1"), message()));
    const many = Object.fromEntries(Array.from({length: 16}, (_, i) => [`uid${i}`, "n".repeat(40)]));
    await assertSucceeds(setDoc(messageRef("m2"), message({formatting: "{}", replyTo: "m1", mentions: many})));
  });

  it("denies malformed mentions", async () => {
    const tooMany = Object.fromEntries(Array.from({length: 17}, (_, i) => [`uid${i}`, "n"]));
    for (const [index, mentions] of ["Bob", [BOB], null, {}, tooMany, {[BOB]: "n".repeat(1001)}].entries()) {
      await assertFails(setDoc(messageRef(`bad${index}`), message({mentions})));
    }
    await assertFails(setDoc(messageRef("gif"), message({
      text: "GIF", gif: {url: "https://static.klipy.com/a.gif", width: 10, height: 10},
    })));
    const photo = message({type: "image", mediaPath: `chats/${chatId}/media/${ALICE}/p1.jpg`});
    await assertFails(setDoc(messageRef("p1"), photo));
    delete photo.mentions;
    await assertSucceeds(setDoc(messageRef("p1"), photo));
  });

  it("allows reactions and edits but never changes who is mentioned", async () => {
    await assertSucceeds(setDoc(messageRef("m1"), message()));
    await assertSucceeds(updateDoc(doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "m1"), {
      [`reactions.${BOB}`]: "heart",
    }));
    await assertSucceeds(updateDoc(messageRef("m1"), {text: "Hey @Bob", editedAt: serverTimestamp()}));
    await assertFails(updateDoc(messageRef("m1"), {mentions: {[BOB]: "Bobby"}}));
    await assertFails(updateDoc(messageRef("m1"), {
      text: "Hey", editedAt: serverTimestamp(), mentions: deleteField(),
    }));
  });

  it("lets the sender delete it, also from an app that leaves mentions behind", async () => {
    const tombstone = {
      text: deleteField(), deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    };
    await assertSucceeds(setDoc(messageRef("m1"), message()));
    await assertSucceeds(updateDoc(messageRef("m1"), {...tombstone, mentions: deleteField()}));
    await assertSucceeds(setDoc(messageRef("m2"), message()));
    await assertFails(updateDoc(messageRef("m2"), {...tombstone, mentions: {[BOB]: "Other"}}));
    await assertSucceeds(updateDoc(messageRef("m2"), tombstone));
  });
});

describe("replies", () => {
  const chatId = `${ALICE}_${BOB}`;
  const media = (id, ext) => `chats/${chatId}/media/${ALICE}/${id}.${ext}`;
  const messageRef = (id) => doc(authed(ALICE, ALICE_PHONE), "chats", chatId, "messages", id);
  const reply = (extra = {}) => ({
    senderId: ALICE, type: "text", text: "Yes", replyTo: "orig_1-A", createdAt: serverTimestamp(), ...extra,
  });

  beforeEach(async () => {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId), {
        ...dmChat(), createdAt: new Date(), updatedAt: new Date(),
      });
    });
  });

  it("lets a member reply with text, a GIF, a photo, a video or a voice message", async () => {
    await assertSucceeds(setDoc(messageRef("r1"), reply({formatting: "{}"})));
    await assertSucceeds(setDoc(messageRef("r2"), reply({
      text: "GIF", gif: {url: "https://static.klipy.com/a.gif", width: 10, height: 10, title: "Hi"},
    })));
    for (const [id, type, ext, contentType] of [
      ["r3", "image", "jpg", "image/jpeg"], ["r4", "video", "mp4", "video/mp4"], ["r5", "audio", "m4a", "audio/mp4"],
    ]) {
      const message = reply({
        type, mediaPath: media(id, ext), contentType, sizeBytes: 1000,
        ...(type === "audio" ? {waveform: "0123"} : {thumbnailPath: media(`${id}_thumb`, "jpg"), width: 9, height: 9}),
        ...(type === "image" ? {} : {durationSeconds: 3}),
      });
      delete message.text;
      await assertSucceeds(setDoc(messageRef(id), message));
    }
  });

  it("denies a malformed replyTo", async () => {
    for (const [index, replyTo] of ["", "a/b", "a".repeat(129), 7, null, {id: "x"}].entries()) {
      await assertFails(setDoc(messageRef(`bad${index}`), reply({replyTo})));
    }
  });

  it("allows reactions and edits on a reply but never changes what it replies to", async () => {
    await assertSucceeds(setDoc(messageRef("r1"), reply()));
    await assertSucceeds(updateDoc(doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "r1"), {
      [`reactions.${BOB}`]: "heart",
    }));
    await assertSucceeds(updateDoc(messageRef("r1"), {text: "No", editedAt: serverTimestamp()}));
    await assertFails(updateDoc(messageRef("r1"), {replyTo: "other"}));
    await assertFails(updateDoc(messageRef("r1"), {replyTo: deleteField()}));
    await assertFails(updateDoc(messageRef("r1"), {text: "Hm", editedAt: serverTimestamp(), replyTo: "other"}));
    await assertSucceeds(setDoc(messageRef("t1"), {
      senderId: ALICE, type: "text", text: "Hi", createdAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(messageRef("t1"), {replyTo: "r1"}));
  });

  it("lets the sender delete a reply, also from an app that leaves replyTo behind", async () => {
    const tombstone = {
      text: deleteField(), deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    };
    await assertSucceeds(setDoc(messageRef("r1"), reply()));
    await assertSucceeds(updateDoc(messageRef("r1"), {...tombstone, replyTo: deleteField()}));
    await assertSucceeds(setDoc(messageRef("r2"), reply()));
    await assertFails(updateDoc(messageRef("r2"), {...tombstone, replyTo: "other"}));
    await assertSucceeds(updateDoc(messageRef("r2"), tombstone));
  });

  it("allows reactions and read marks on a fully filled video reply (expression limit)", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "vid"), {
        ...reply({type: "video", text: "Caption", mediaPath: media("vid", "mp4")}),
        thumbnailPath: media("vid_thumb", "jpg"),
        contentType: "video/mp4", width: 100, height: 100, durationSeconds: 3, sizeBytes: 1000,
        reactions: {[ALICE]: "heart"}, tapbacks: {[ALICE]: "heart"}, readBy: {[ALICE]: new Date()},
        createdAt: new Date(),
      });
    });
    await assertSucceeds(updateDoc(doc(authed(BOB, BOB_PHONE), "chats", chatId, "messages", "vid"), {
      [`reactions.${BOB}`]: "laugh", [`tapbacks.${BOB}`]: "laugh", [`readBy.${BOB}`]: serverTimestamp(),
    }));
  });
});

describe("polls", () => {
  const groupId = "poll-group";
  const OUTSIDER = "dave";
  const OUTSIDER_PHONE = "+15555550103";

  async function seed() {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", groupId), {
        ...groupChat(), createdAt: new Date(), updatedAt: new Date(),
      });
    });
  }

  function pollMessage(poll = {}, extra = {}) {
    return {
      senderId: ALICE,
      type: "text",
      text: "Poll: Pizza or tacos?\n• Pizza\n• Tacos",
      poll: {question: "Pizza or tacos?", options: ["Pizza", "Tacos"], ...poll},
      createdAt: serverTimestamp(),
      ...extra,
    };
  }

  const pollRef = (db, id = "p1") => doc(db, "chats", groupId, "messages", id);
  const alice = () => authed(ALICE, ALICE_PHONE);
  const bob = () => authed(BOB, BOB_PHONE);

  async function seedPoll(votes) {
    await seed();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(pollRef(context.firestore()), {
        ...pollMessage(), createdAt: new Date(), ...(votes ? {votes} : {}),
      });
    });
  }

  it("lets members post a poll, vote, change their vote and take it back", async () => {
    await seed();
    await assertSucceeds(setDoc(pollRef(alice()), pollMessage()));
    await assertSucceeds(updateDoc(pollRef(alice()), {[`votes.${ALICE}`]: 0}));
    await assertSucceeds(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: 0}));
    await assertSucceeds(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: 1}));
    const snapshot = await assertSucceeds(getDoc(pollRef(bob())));
    assert.deepEqual(snapshot.data().votes, {[ALICE]: 0, [BOB]: 1});
    await assertSucceeds(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: deleteField()}));
  });

  it("denies changing, adding or removing someone else's vote", async () => {
    await seedPoll({[ALICE]: 0});
    // Bob, and Alice as the sender of the poll.
    await assertFails(updateDoc(pollRef(bob()), {[`votes.${ALICE}`]: 1}));
    await assertFails(updateDoc(pollRef(bob()), {[`votes.${ALICE}`]: deleteField()}));
    await assertFails(updateDoc(pollRef(bob()), {votes: {[BOB]: 1}}));
    await assertFails(updateDoc(pollRef(bob()), {votes: deleteField()}));
    await assertFails(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: 1, [`votes.${CARA}`]: 1}));
    await assertFails(updateDoc(pollRef(alice()), {[`votes.${BOB}`]: 1}));
  });

  it("denies votes for choices that don't exist, from outsiders, and on other messages", async () => {
    await seedPoll();
    for (const value of [2, -1, 0.5, "0", true, null]) {
      await assertFails(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: value}));
    }
    await assertFails(updateDoc(pollRef(bob()), {votes: 0}));
    await assertFails(updateDoc(pollRef(authed(OUTSIDER, OUTSIDER_PHONE)), {[`votes.${OUTSIDER}`]: 0}));
    await assertSucceeds(setDoc(pollRef(alice(), "t1"), {
      senderId: ALICE, type: "text", text: "Hi", createdAt: serverTimestamp(),
    }));
    await assertFails(updateDoc(pollRef(bob(), "t1"), {[`votes.${BOB}`]: 0}));
    await assertFails(updateDoc(pollRef(alice(), "t1"), {poll: pollMessage().poll}));
  });

  it("denies changing a sent poll", async () => {
    await seedPoll({[BOB]: 0});
    await assertFails(updateDoc(pollRef(alice()), {"poll.question": "Changed?"}));
    await assertFails(updateDoc(pollRef(alice()), {"poll.options": ["Tacos", "Pizza"]}));
    await assertFails(updateDoc(pollRef(alice()), {text: "Changed", editedAt: serverTimestamp()}));
    await assertFails(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: 1, "poll.question": "Changed?"}));
  });

  it("denies malformed polls and polls that start with votes", async () => {
    await seed();
    const options = (count) => Array.from({length: count}, (_, index) => `Choice ${index}`);
    const bad = [
      pollMessage({question: ""}),
      pollMessage({question: "a".repeat(301)}),
      pollMessage({question: 5}),
      pollMessage({options: ["Pizza"]}),
      pollMessage({options: options(11)}),
      pollMessage({options: ["Pizza", "Pizza"]}),
      pollMessage({options: ["Pizza", ""]}),
      pollMessage({options: ["Pizza", 5]}),
      pollMessage({options: [...options(9), "a".repeat(101)]}),
      pollMessage({options: "Pizza"}),
      pollMessage({closed: true}),
      pollMessage({}, {poll: "Pizza?"}),
      pollMessage({}, {votes: {[BOB]: 0}}),
      pollMessage({}, {votes: {}}),
      pollMessage({}, {formatting: "{}"}),
      pollMessage({}, {type: "image", mediaPath: `chats/${groupId}/media/${ALICE}/x.jpg`}),
    ];
    for (const [index, message] of bad.entries()) {
      await assertFails(setDoc(pollRef(alice(), `bad${index}`), message));
    }
  });

  it("allows the largest poll, and votes, reactions and deletion on it (expression limit)", async () => {
    await seed();
    const options = Array.from({length: 10}, (_, index) => String(index).repeat(100));
    const message = pollMessage({question: "q".repeat(300), options}, {
      text: "t".repeat(4000), reactions: {}, tapbacks: {}, readBy: {[ALICE]: serverTimestamp()},
    });
    await assertSucceeds(setDoc(pollRef(alice()), message));
    await assertSucceeds(updateDoc(pollRef(alice()), {[`votes.${ALICE}`]: 9}));
    await assertSucceeds(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: 9}));
    await assertSucceeds(updateDoc(pollRef(bob()), {
      [`reactions.${BOB}`]: "laugh", [`tapbacks.${BOB}`]: "laugh", [`readBy.${BOB}`]: serverTimestamp(),
    }));
    const tombstone = {
      text: deleteField(), reactions: deleteField(), tapbacks: deleteField(), readBy: deleteField(),
      deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    };
    await assertFails(updateDoc(pollRef(alice()), tombstone));
    await assertFails(updateDoc(pollRef(alice()), {...tombstone, poll: deleteField()}));
    await assertSucceeds(updateDoc(pollRef(alice()), {...tombstone, poll: deleteField(), votes: deleteField()}));
    await assertFails(updateDoc(pollRef(bob()), {[`votes.${BOB}`]: 0}));
  });
});

describe("delete for everyone (soft delete)", () => {
  const chatId = `${ALICE}_${BOB}`;
  const groupId = "group-1";

  async function seed() {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", chatId), {...dmChat(), createdAt: new Date(), updatedAt: new Date()});
      await setDoc(doc(db, "chats", groupId), {...groupChat(), createdAt: new Date(), updatedAt: new Date()});
      await setDoc(doc(db, "chats", chatId, "messages", "t1"), {
        senderId: ALICE,
        type: "text",
        text: "Secret",
        createdAt: new Date(),
        reactions: {[BOB]: "heart"},
        readBy: {[BOB]: new Date()},
      });
      await setDoc(doc(db, "chats", chatId, "messages", "img1"), {
        senderId: ALICE,
        type: "image",
        mediaPath: `chats/${chatId}/media/${ALICE}/img1.jpg`,
        thumbnailPath: `chats/${chatId}/media/${ALICE}/img1_thumb.jpg`,
        contentType: "image/jpeg",
        width: 100,
        height: 100,
        sizeBytes: 1000,
        createdAt: new Date(),
      });
      await setDoc(doc(db, "chats", groupId, "messages", "g1"), {
        senderId: BOB,
        type: "text",
        text: "Bob's group note",
        createdAt: new Date(),
      });
    });
  }

  // Mirrors ChatRepository.deleteForEveryone on iOS.
  function softDelete(uid, extra = {}) {
    return {
      text: deleteField(),
      mediaPath: deleteField(),
      thumbnailPath: deleteField(),
      contentType: deleteField(),
      width: deleteField(),
      height: deleteField(),
      durationSeconds: deleteField(),
      sizeBytes: deleteField(),
      reactions: deleteField(),
      tapbacks: deleteField(),
      readBy: deleteField(),
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: uid,
      ...extra,
    };
  }

  async function seedTombstone() {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", chatId, "messages", "dead"), {
        senderId: ALICE,
        type: "text",
        createdAt: new Date(),
        deleted: true,
        deletedAt: new Date(),
        deletedBy: ALICE,
      });
    });
  }

  it("lets the sender soft-delete their own text and media messages", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId, "messages", "t1"), softDelete(ALICE)));
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId, "messages", "img1"), softDelete(ALICE)));
  });

  it("lets other members read the tombstone, which keeps no content", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(alice, "chats", chatId, "messages", "t1"), softDelete(ALICE)));
    const bob = authed(BOB, BOB_PHONE);
    const snap = await assertSucceeds(getDoc(doc(bob, "chats", chatId, "messages", "t1")));
    const data = snap.data();
    if (data.deleted !== true || data.deletedBy !== ALICE || !data.deletedAt) {
      throw new Error("tombstone fields missing");
    }
    for (const key of ["text", "reactions", "readBy"]) {
      if (key in data) throw new Error(`tombstone kept ${key}`);
    }
    const cara = authed(CARA, CARA_PHONE);
    await assertFails(getDoc(doc(cara, "chats", chatId, "messages", "t1")));
  });

  it("denies another member deleting someone else's message", async () => {
    await seed();
    const bob = authed(BOB, BOB_PHONE);
    await assertFails(updateDoc(doc(bob, "chats", chatId, "messages", "t1"), softDelete(BOB)));
    await assertFails(updateDoc(doc(bob, "chats", chatId, "messages", "t1"), softDelete(ALICE)));
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(doc(alice, "chats", groupId, "messages", "g1"), softDelete(ALICE)));
    const cara = authed(CARA, CARA_PHONE);
    await assertFails(updateDoc(doc(cara, "chats", groupId, "messages", "g1"), softDelete(CARA)));
  });

  it("denies a soft delete that keeps text, media, or reactions", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const t1 = doc(alice, "chats", chatId, "messages", "t1");
    const img1 = doc(alice, "chats", chatId, "messages", "img1");
    const {text: _t, ...keepText} = softDelete(ALICE);
    await assertFails(updateDoc(t1, keepText));
    await assertFails(updateDoc(t1, softDelete(ALICE, {text: "still here"})));
    const {reactions: _r, ...keepReactions} = softDelete(ALICE);
    await assertFails(updateDoc(t1, keepReactions));
    const {mediaPath: _m, ...keepMedia} = softDelete(ALICE);
    await assertFails(updateDoc(img1, keepMedia));
    const {thumbnailPath: _th, ...keepThumb} = softDelete(ALICE);
    await assertFails(updateDoc(img1, keepThumb));
  });

  it("denies a soft delete with a client time, wrong deleter, or non-true flag", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const t1 = doc(alice, "chats", chatId, "messages", "t1");
    await assertFails(updateDoc(t1, softDelete(ALICE, {deletedAt: new Date(2020, 0, 1)})));
    await assertFails(updateDoc(t1, softDelete(BOB)));
    await assertFails(updateDoc(t1, softDelete(ALICE, {deleted: false})));
    await assertFails(updateDoc(t1, softDelete(ALICE, {deleted: "yes"})));
    await assertFails(updateDoc(t1, softDelete(ALICE, {senderId: BOB})));
    await assertFails(updateDoc(t1, softDelete(ALICE, {type: "image"})));
  });

  it("denies un-deleting, editing, re-deleting, or reacting to a tombstone", async () => {
    await seed();
    await seedTombstone();
    const alice = authed(ALICE, ALICE_PHONE);
    const dead = doc(alice, "chats", chatId, "messages", "dead");
    await assertFails(updateDoc(dead, {deleted: false}));
    await assertFails(updateDoc(dead, {deleted: deleteField(), deletedAt: deleteField(), deletedBy: deleteField()}));
    await assertFails(updateDoc(dead, {
      deleted: deleteField(), deletedAt: deleteField(), deletedBy: deleteField(), text: "back again",
    }));
    await assertFails(updateDoc(dead, {text: "sneaky"}));
    await assertFails(updateDoc(dead, softDelete(ALICE)));
    await assertFails(updateDoc(dead, {[`reactions.${ALICE}`]: "heart"}));
    await assertFails(updateDoc(dead, {[`readBy.${ALICE}`]: serverTimestamp()}));
    const bob = authed(BOB, BOB_PHONE);
    await assertFails(updateDoc(doc(bob, "chats", chatId, "messages", "dead"), {[`reactions.${BOB}`]: "heart"}));
    await assertFails(updateDoc(doc(bob, "chats", chatId, "messages", "dead"), {[`readBy.${BOB}`]: serverTimestamp()}));
  });

  it("denies marking a message deleted through the reaction / read-receipt path", async () => {
    await seed();
    const bob = authed(BOB, BOB_PHONE);
    const t1 = doc(bob, "chats", chatId, "messages", "t1");
    await assertFails(updateDoc(t1, {[`reactions.${BOB}`]: "laugh", deleted: true}));
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(doc(alice, "chats", chatId, "messages", "t1"), {
      [`reactions.${ALICE}`]: "laugh",
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: ALICE,
    }));
  });

  it("denies creating a message that is already deleted", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(alice, "chats", chatId, "messages", "new1"), {
      senderId: ALICE,
      type: "text",
      text: "x",
      createdAt: serverTimestamp(),
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: ALICE,
    }));
  });

  it("denies hard-deleting message documents, even your own", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(deleteDoc(doc(alice, "chats", chatId, "messages", "t1")));
    const bob = authed(BOB, BOB_PHONE);
    await assertFails(deleteDoc(doc(bob, "chats", chatId, "messages", "t1")));
  });

  it("keeps reactions and read receipts working on live messages", async () => {
    await seed();
    const bob = authed(BOB, BOB_PHONE);
    const t1 = doc(bob, "chats", chatId, "messages", "t1");
    await assertSucceeds(updateDoc(t1, {[`reactions.${BOB}`]: "laugh"}));
    await assertSucceeds(updateDoc(t1, {[`reactions.${BOB}`]: deleteField()}));
    await assertSucceeds(updateDoc(t1, {[`readBy.${BOB}`]: serverTimestamp()}));
    const img1 = doc(bob, "chats", chatId, "messages", "img1");
    await assertSucceeds(updateDoc(img1, {[`reactions.${BOB}`]: "heart"}));
  });

  it("lets the sender soft-delete and update the chat preview in one batch", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const batch = writeBatch(alice);
    batch.update(doc(alice, "chats", chatId, "messages", "t1"), softDelete(ALICE));
    batch.update(doc(alice, "chats", chatId), {
      lastMessageText: "Message deleted by Alice",
      updatedAt: serverTimestamp(),
    });
    await assertSucceeds(batch.commit());
  });
});

describe("editing a text message", () => {
  const chatId = `${ALICE}_${BOB}`;

  async function seed(messages = {}) {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", chatId), {...dmChat(), createdAt: new Date(), updatedAt: new Date()});
      const all = {
        t1: {senderId: ALICE, type: "text", text: "Helo", reactions: {[BOB]: "heart"}, readBy: {[BOB]: new Date()}},
        img1: {senderId: ALICE, type: "image", mediaPath: `chats/${chatId}/media/${ALICE}/img1.jpg`},
        ...messages,
      };
      for (const [id, data] of Object.entries(all)) {
        await setDoc(doc(db, "chats", chatId, "messages", id), {createdAt: new Date(), ...data});
      }
    });
  }

  const message = (db, id) => doc(db, "chats", chatId, "messages", id);
  // Mirrors ChatRepository.editText on iOS.
  const edit = (text, extra = {}) => ({text, editedAt: serverTimestamp(), ...extra});

  it("lets the sender edit repeatedly, and other members see it marked", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(message(alice, "t1"), edit("Hello")));
    await assertSucceeds(updateDoc(message(alice, "t1"), edit("Hello!")));
    const snap = await assertSucceeds(getDoc(message(authed(BOB, BOB_PHONE), "t1")));
    const data = snap.data();
    if (data.text !== "Hello!" || !data.editedAt || data.reactions[BOB] !== "heart") {
      throw new Error("edit not visible, or reactions lost");
    }
  });

  it("lets the sender edit and update the chat preview in one batch", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const batch = writeBatch(alice);
    batch.update(message(alice, "t1"), edit("Hello"));
    batch.update(doc(alice, "chats", chatId), {lastMessageText: "Hello", updatedAt: serverTimestamp()});
    await assertSucceeds(batch.commit());
  });

  it("denies anyone else editing it", async () => {
    await seed();
    await assertFails(updateDoc(message(authed(BOB, BOB_PHONE), "t1"), edit("Not me")));
    await assertFails(updateDoc(message(authed(CARA, CARA_PHONE), "t1"), edit("Not me")));
    await assertFails(updateDoc(message(testEnv.unauthenticatedContext().firestore(), "t1"), edit("Not me")));
  });

  it("denies an edit that isn't marked with the server time", async () => {
    await seed({e1: {senderId: ALICE, type: "text", text: "Hi", editedAt: new Date()}});
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(message(alice, "t1"), {text: "Hello"}));
    await assertFails(updateDoc(message(alice, "t1"), edit("Hello", {editedAt: new Date(2020, 0, 1)})));
    await assertFails(updateDoc(message(alice, "e1"), {text: "Hello"}));
    await assertFails(updateDoc(message(alice, "e1"), {editedAt: deleteField()}));
  });

  it("denies blank or oversize text and changing anything else", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const t1 = message(alice, "t1");
    await assertFails(updateDoc(t1, edit("")));
    await assertFails(updateDoc(t1, edit("a".repeat(4001))));
    await assertFails(updateDoc(t1, edit(deleteField())));
    await assertFails(updateDoc(t1, edit("Hello", {createdAt: serverTimestamp()})));
    await assertFails(updateDoc(t1, edit("Hello", {senderId: BOB})));
    await assertFails(updateDoc(t1, edit("Hello", {type: "image"})));
    await assertFails(updateDoc(t1, edit("Hello", {reactions: {}})));
    await assertFails(updateDoc(t1, edit("Hello", {extra: 1})));
  });

  it("denies editing media and deleted messages, and creating one already edited", async () => {
    await seed({dead: {senderId: ALICE, type: "text", deleted: true, deletedAt: new Date(), deletedBy: ALICE}});
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(message(alice, "img1"), edit("Caption")));
    await assertFails(updateDoc(message(alice, "dead"), edit("Back")));
    await assertFails(setDoc(message(alice, "new1"), edit("New", {
      senderId: ALICE, type: "text", createdAt: serverTimestamp(),
    })));
  });

  it("keeps reactions, read receipts and deleting working on an edited message", async () => {
    const edited = {senderId: ALICE, type: "text", text: "Hi", editedAt: new Date()};
    await seed({e1: edited, e2: edited, e3: edited});
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(updateDoc(message(bob, "e1"), {[`reactions.${BOB}`]: "laugh"}));
    await assertSucceeds(updateDoc(message(bob, "e1"), {[`readBy.${BOB}`]: serverTimestamp()}));
    await assertFails(updateDoc(message(bob, "e1"), {[`reactions.${BOB}`]: "heart", editedAt: serverTimestamp()}));

    const alice = authed(ALICE, ALICE_PHONE);
    const remove = {
      text: deleteField(), reactions: deleteField(), readBy: deleteField(),
      deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    };
    await assertSucceeds(updateDoc(message(alice, "e1"), {...remove, editedAt: deleteField()}));
    // App versions from before editing leave editedAt behind.
    await assertSucceeds(updateDoc(message(alice, "e2"), remove));
    await assertFails(updateDoc(message(alice, "e3"), {...remove, editedAt: serverTimestamp()}));
    await assertFails(updateDoc(message(alice, "t1"), {...remove, editedAt: serverTimestamp()}));
  });
});

describe("formatted text messages", () => {
  const chatId = `${ALICE}_${BOB}`;
  const FORMATTING = '{"h":"1","p":[],"r":[{"b":true,"n":2,"s":0}],"v":1}';
  const message = (db, id) => doc(db, "chats", chatId, "messages", id);
  const text = (extra = {}) => ({senderId: ALICE, type: "text", text: "Hi", ...extra});

  async function seed(messages = {}) {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", chatId), {...dmChat(), createdAt: new Date(), updatedAt: new Date()});
      for (const [id, data] of Object.entries(messages)) {
        await setDoc(message(db, id), {createdAt: new Date(), ...data});
      }
    });
  }

  it("allows sending one, with a size limit and only on text", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const send = (id, data) => setDoc(message(alice, id), {createdAt: serverTimestamp(), ...data});
    await assertSucceeds(send("ok", text({formatting: FORMATTING})));
    await assertSucceeds(send("max", text({formatting: "a".repeat(20000)})));
    await assertFails(send("long", text({formatting: "a".repeat(20001)})));
    await assertFails(send("empty", text({formatting: ""})));
    await assertFails(send("map", text({formatting: {bold: true}})));
    await assertFails(send("img", {
      senderId: ALICE, type: "image", mediaPath: `chats/${chatId}/media/${ALICE}/img.jpg`, formatting: FORMATTING,
    }));
  });

  it("lets only the sender change it, as a marked edit", async () => {
    await seed({m1: text({formatting: FORMATTING}), m2: text()});
    const alice = authed(ALICE, ALICE_PHONE);
    const bob = authed(BOB, BOB_PHONE);
    const editedAt = serverTimestamp();
    await assertSucceeds(updateDoc(message(alice, "m1"), {text: "Hello", formatting: FORMATTING + " ", editedAt}));
    await assertSucceeds(updateDoc(message(alice, "m1"), {text: "Hello", formatting: deleteField(), editedAt}));
    await assertSucceeds(updateDoc(message(alice, "m2"), {formatting: FORMATTING, editedAt}));
    // App versions from before formatting change only the text.
    await assertSucceeds(updateDoc(message(alice, "m2"), {text: "Old app", editedAt}));
    await assertFails(updateDoc(message(alice, "m2"), {formatting: "{}"}));
    await assertFails(updateDoc(message(alice, "m2"), {formatting: "a".repeat(20001), editedAt}));
    await assertFails(updateDoc(message(bob, "m2"), {formatting: "{}", editedAt}));
  });

  it("keeps reactions, read receipts and deleting working", async () => {
    const formatted = text({formatting: FORMATTING, reactions: {[BOB]: "heart"}, editedAt: new Date()});
    await seed({m1: formatted, m2: formatted, m3: formatted});
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(updateDoc(message(bob, "m1"), {[`reactions.${BOB}`]: "laugh"}));
    await assertSucceeds(updateDoc(message(bob, "m1"), {[`readBy.${BOB}`]: serverTimestamp()}));
    await assertFails(updateDoc(message(bob, "m1"), {[`reactions.${BOB}`]: "heart", formatting: "{}"}));

    const alice = authed(ALICE, ALICE_PHONE);
    const remove = {
      text: deleteField(), reactions: deleteField(), readBy: deleteField(), editedAt: deleteField(),
      deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    };
    await assertSucceeds(updateDoc(message(alice, "m1"), {...remove, formatting: deleteField()}));
    // App versions from before formatting leave it behind.
    await assertSucceeds(updateDoc(message(alice, "m2"), remove));
    await assertFails(updateDoc(message(alice, "m3"), {...remove, formatting: "{}"}));
  });
});

describe("message celebrations", () => {
  const chatId = `${ALICE}_${BOB}`;
  const EFFECTS = [
    "confetti", "balloons", "fireworks", "boom", "hearts", "kiss", "lasers", "disco",
    "shout", "slam", "snow", "stars", "spotlight", "invisibleInk",
  ];
  const message = (db, id) => doc(db, "chats", chatId, "messages", id);
  const text = (extra = {}) => ({senderId: ALICE, type: "text", text: "Hi", ...extra});

  async function seed(messages = {}) {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", chatId), {...dmChat(), createdAt: new Date(), updatedAt: new Date()});
      for (const [id, data] of Object.entries(messages)) {
        await setDoc(message(db, id), {createdAt: new Date(), ...data});
      }
    });
  }

  it("allows sending every effect, only known ones and only on text", async () => {
    await seed();
    const alice = authed(ALICE, ALICE_PHONE);
    const send = (id, data) => setDoc(message(alice, id), {createdAt: serverTimestamp(), ...data});
    for (const celebration of EFFECTS) await assertSucceeds(send(celebration, text({celebration})));
    await assertSucceeds(send("formatted", text({celebration: "boom", formatting: "{}"})));
    for (const [index, celebration] of ["", "tornado", 1, null, ["boom"], {boom: true}].entries()) {
      await assertFails(send(`bad${index}`, text({celebration})));
    }
    await assertFails(send("img", {
      senderId: ALICE, type: "image", mediaPath: `chats/${chatId}/media/${ALICE}/img.jpg`, celebration: "boom",
    }));
    await assertFails(send("poll", text({
      poll: {question: "Pizza?", options: ["Yes", "No"]}, celebration: "boom",
    })));
  });

  it("lets only the sender change or remove it, as a marked edit", async () => {
    await seed({m1: text({celebration: "confetti"}), m2: text()});
    const alice = authed(ALICE, ALICE_PHONE);
    const bob = authed(BOB, BOB_PHONE);
    const editedAt = serverTimestamp();
    await assertSucceeds(updateDoc(message(alice, "m1"), {celebration: "snow", editedAt}));
    // App versions from before celebrations change only the text.
    await assertSucceeds(updateDoc(message(alice, "m1"), {text: "Old app", editedAt}));
    await assertSucceeds(updateDoc(message(alice, "m1"), {celebration: deleteField(), editedAt}));
    await assertSucceeds(updateDoc(message(alice, "m2"), {text: "Hello", celebration: "boom", editedAt}));
    await assertFails(updateDoc(message(alice, "m2"), {celebration: "snow"}));
    await assertFails(updateDoc(message(alice, "m2"), {celebration: "tornado", editedAt}));
    await assertFails(updateDoc(message(bob, "m2"), {celebration: "snow", editedAt}));
  });

  it("keeps reactions, read receipts and deleting working", async () => {
    const festive = text({celebration: "hearts"});
    await seed({m1: festive, m2: festive, m3: festive});
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(updateDoc(message(bob, "m1"), {[`reactions.${BOB}`]: "laugh"}));
    await assertSucceeds(updateDoc(message(bob, "m1"), {[`readBy.${BOB}`]: serverTimestamp()}));
    await assertFails(updateDoc(message(bob, "m1"), {[`reactions.${BOB}`]: "heart", celebration: "boom"}));

    const alice = authed(ALICE, ALICE_PHONE);
    const remove = {
      text: deleteField(), reactions: deleteField(), readBy: deleteField(),
      deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    };
    await assertSucceeds(updateDoc(message(alice, "m1"), {...remove, celebration: deleteField()}));
    // App versions from before celebrations leave it behind.
    await assertSucceeds(updateDoc(message(alice, "m2"), remove));
    await assertFails(updateDoc(message(alice, "m3"), {...remove, celebration: "boom"}));
  });
});

describe("shared thread style", () => {
  const dmId = `${ALICE}_${BOB}`;
  const groupId = "group1";
  const STYLES = ["bubbles", "leftAligned", "compact", "notes", "stickyNote"];

  async function seedChats(extra = {}) {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      const times = {createdAt: new Date(), updatedAt: new Date()};
      await setDoc(doc(db, "chats", dmId), {...dmChat(), ...times, ...extra});
      await setDoc(doc(db, "chats", groupId), {...groupChat(), ...times, ...extra});
    });
  }

  it("lets any member set every valid style in DMs and groups", async () => {
    await seedChats();
    const members = [
      [authed(ALICE, ALICE_PHONE), [dmId, groupId]],
      [authed(BOB, BOB_PHONE), [dmId, groupId]],
      [authed(CARA, CARA_PHONE), [groupId]],
    ];
    for (const [db, chatIds] of members) {
      for (const chatId of chatIds) {
        for (const threadStyle of STYLES) {
          await assertSucceeds(updateDoc(doc(db, "chats", chatId), {threadStyle}));
        }
      }
    }
  });

  it("delivers one member's change to another member's live listener", async () => {
    await seedChats();
    const bobChat = doc(authed(BOB, BOB_PHONE), "chats", dmId);
    let unsubscribe = () => {};
    let timer;
    const seen = new Promise((done, fail) => {
      timer = setTimeout(() => fail(new Error("listener never saw the style")), 5000);
      unsubscribe = onSnapshot(bobChat, (snapshot) => {
        if (snapshot.data()?.threadStyle === "notes") done();
      }, fail);
    });
    try {
      await assertSucceeds(updateDoc(doc(authed(ALICE, ALICE_PHONE), "chats", dmId), {threadStyle: "notes"}));
      await seen;
    } finally {
      clearTimeout(timer);
      unsubscribe();
    }
  });

  it("allows setting the style that is already set", async () => {
    await seedChats({threadStyle: "compact"});
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(updateDoc(doc(bob, "chats", dmId), {threadStyle: "compact"}));
  });

  it("denies invalid values and removing the style", async () => {
    await seedChats({threadStyle: "compact"});
    const alice = authed(ALICE, ALICE_PHONE);
    for (const threadStyle of ["", "Bubbles", "sparkles", "stickynote", "Sticky Note", 1, true, null, ["notes"], {style: "notes"}, deleteField()]) {
      await assertFails(updateDoc(doc(alice, "chats", dmId), {threadStyle}));
      await assertFails(updateDoc(doc(alice, "chats", groupId), {threadStyle}));
    }
  });

  it("denies non-members and signed-out users", async () => {
    await seedChats();
    const cara = authed(CARA, CARA_PHONE);
    const anon = testEnv.unauthenticatedContext().firestore();
    await assertFails(updateDoc(doc(cara, "chats", dmId), {threadStyle: "notes"}));
    await assertFails(updateDoc(doc(anon, "chats", dmId), {threadStyle: "notes"}));
  });

  it("denies changing anything else along with the style", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    for (const other of [
      {updatedAt: serverTimestamp()},
      {updatedAt: serverTimestamp(), title: "Renamed"},
      {updatedAt: serverTimestamp(), lastMessageText: "Hi"},
      {[`mutedBy.${ALICE}`]: true},
      {[`mutedBy.${BOB}`]: true},
      {createdBy: BOB},
      {memberIds: [ALICE, BOB]},
      {extra: "field"},
    ]) {
      await assertFails(updateDoc(doc(alice, "chats", groupId), {threadStyle: "notes", ...other}));
    }
  });

  it("denies creating a chat with a style already set", async () => {
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(alice, "chats", dmId), {...dmChat(), threadStyle: "notes"}));
    await assertFails(setDoc(doc(alice, "chats", groupId), {...groupChat(), threadStyle: "notes"}));
  });

  it("keeps the other chat updates working once a style is set", async () => {
    await seedChats({threadStyle: "leftAligned"});
    const bob = authed(BOB, BOB_PHONE);
    const group = doc(bob, "chats", groupId);
    await assertSucceeds(updateDoc(group, {[`typingAt.${BOB}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(group, {title: "Renamed", updatedAt: serverTimestamp()}));
    await assertSucceeds(updateDoc(group, {
      lastMessageText: "Hi",
      lastMessageSenderId: BOB,
      lastMessageAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(group, {
      memberIds: [ALICE, CARA],
      memberPhones: {[ALICE]: ALICE_PHONE, [CARA]: CARA_PHONE},
      updatedAt: serverTimestamp(),
    }));
  });

  it("works in a full 16-member group with every optional field present", async () => {
    const ids = [ALICE, ...Array.from({length: 15}, (_, i) => `member${i}`)];
    const mapOf = (value) => Object.fromEntries(ids.map((id) => [id, value]));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", groupId), {
        ...groupChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
        memberIds: ids,
        memberPhones: mapOf(ALICE_PHONE),
        lastMessageText: "Hi",
        lastMessageSenderId: ALICE,
        lastMessageAt: new Date(),
        typingAt: mapOf(new Date()),
        lastReadAt: mapOf(new Date()),
        mutedBy: mapOf(false),
      });
    });
    const alice = authed(ALICE, ALICE_PHONE);
    await assertSucceeds(updateDoc(doc(alice, "chats", groupId), {threadStyle: "notes"}));
    await assertSucceeds(updateDoc(doc(alice, "chats", groupId), {[`mutedBy.${ALICE}`]: true}));
  });
});

describe("shared chat background", () => {
  const dmId = `${ALICE}_${BOB}`;
  const groupId = "group1";
  const pathFor = (chatId, id = "bg-1") => `chats/${chatId}/background/${id}.jpg`;

  async function seedChats(extra = {}) {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      const dates = {createdAt: new Date(), updatedAt: new Date()};
      await setDoc(doc(db, "chats", dmId), {...dmChat(), ...dates, ...extra});
      await setDoc(doc(db, "chats", groupId), {...groupChat(), ...dates, ...extra});
    });
  }

  it("lets any member set, replace and remove it", async () => {
    await seedChats({threadStyle: "notes"});
    const alice = authed(ALICE, ALICE_PHONE);
    const bob = authed(BOB, BOB_PHONE);
    for (const chatId of [dmId, groupId]) {
      await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {backgroundPath: pathFor(chatId)}));
      await assertSucceeds(updateDoc(doc(bob, "chats", chatId), {backgroundPath: pathFor(chatId, "bg-2")}));
      await assertSucceeds(updateDoc(doc(alice, "chats", chatId), {backgroundPath: deleteField()}));
    }
  });

  it("denies paths outside this chat's background folder", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    for (const backgroundPath of [
      "", 1, null, true, ["x"], "https://example.com/a.jpg",
      pathFor(groupId),
      `chats/${dmId}/media/${ALICE}/m1.jpg`,
      `chats/${dmId}/background/a.png`,
      `chats/${dmId}/background/a/b.jpg`,
      `chats/${dmId}/background/../b.jpg`,
      `chats/${dmId}/background/.jpg`,
      `${pathFor(dmId)}x`,
    ]) {
      await assertFails(updateDoc(doc(alice, "chats", dmId), {backgroundPath}));
    }
  });

  it("denies non-members, signed-out users, and extra fields", async () => {
    await seedChats();
    const backgroundPath = pathFor(dmId);
    await assertFails(updateDoc(doc(authed(CARA, CARA_PHONE), "chats", dmId), {backgroundPath}));
    await assertFails(updateDoc(doc(testEnv.unauthenticatedContext().firestore(), "chats", dmId), {backgroundPath}));
    const alice = authed(ALICE, ALICE_PHONE);
    for (const other of [{updatedAt: serverTimestamp()}, {threadStyle: "notes"}, {createdBy: BOB}, {extra: 1}]) {
      await assertFails(updateDoc(doc(alice, "chats", dmId), {backgroundPath, ...other}));
    }
  });

  it("lets a member set, replace and remove the area to show with the photo", async () => {
    await seedChats();
    const alice = authed(ALICE, ALICE_PHONE);
    for (const chatId of [dmId, groupId]) {
      const chat = doc(alice, "chats", chatId);
      const set = (id) => ({
        backgroundPath: pathFor(chatId, id),
        backgroundArea: {path: pathFor(chatId, id), x: 0.1, y: 0, width: 0.4, height: 1},
      });
      await assertSucceeds(updateDoc(chat, set("bg-1")));
      await assertSucceeds(updateDoc(chat, set("bg-2")));
      // An app version from before the area existed replaces only the photo.
      await assertSucceeds(updateDoc(chat, {backgroundPath: pathFor(chatId, "bg-3")}));
      await assertSucceeds(updateDoc(chat, {backgroundPath: deleteField(), backgroundArea: deleteField()}));
    }
  });

  it("denies invalid areas", async () => {
    await seedChats();
    const chat = doc(authed(ALICE, ALICE_PHONE), "chats", dmId);
    const backgroundPath = pathFor(dmId);
    const area = {path: backgroundPath, x: 0.1, y: 0.1, width: 0.5, height: 0.5};
    const {x, ...withoutX} = area;
    for (const backgroundArea of [
      null, "x", [], {}, withoutX, {...area, extra: 1}, {...area, path: pathFor(dmId, "other")},
      {...area, x: -0.1}, {...area, x: 0.6}, {...area, y: 0.6}, {...area, width: 0}, {...area, height: "1"},
      {...area, width: NaN},
    ]) {
      await assertFails(updateDoc(chat, {backgroundPath, backgroundArea}));
    }
    // An area without a photo, and with another field.
    await assertFails(updateDoc(chat, {backgroundArea: area}));
    await assertFails(updateDoc(chat, {backgroundPath, backgroundArea: area, threadStyle: "notes"}));
    await assertFails(updateDoc(doc(authed(CARA, CARA_PHONE), "chats", dmId), {backgroundPath, backgroundArea: area}));
    await assertSucceeds(updateDoc(chat, {backgroundPath, backgroundArea: area}));
  });

  it("denies creating a chat with a background already set", async () => {
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(setDoc(doc(alice, "chats", dmId), {...dmChat(), backgroundPath: pathFor(dmId)}));
    await assertFails(setDoc(doc(alice, "chats", dmId), {...dmChat(), backgroundArea: {x: 0, y: 0, width: 1, height: 1}}));
  });

  it("works in a full 16-member group, and the other updates keep working", async () => {
    const ids = [ALICE, ...Array.from({length: 15}, (_, i) => `member${i}`)];
    const mapOf = (value) => Object.fromEntries(ids.map((id) => [id, value]));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", groupId), {
        ...groupChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
        memberIds: ids,
        memberPhones: mapOf(ALICE_PHONE),
        lastMessageText: "Hi",
        lastMessageSenderId: ALICE,
        lastMessageAt: new Date(),
        typingAt: mapOf(new Date()),
        lastReadAt: mapOf(new Date()),
        mutedBy: mapOf(false),
        threadStyle: "notes",
      });
    });
    const group = doc(authed(ALICE, ALICE_PHONE), "chats", groupId);
    await assertSucceeds(updateDoc(group, {
      backgroundPath: pathFor(groupId),
      backgroundArea: {path: pathFor(groupId), x: 0.25, y: 0, width: 0.5, height: 1},
    }));
    await assertSucceeds(updateDoc(group, {threadStyle: "compact"}));
    await assertSucceeds(updateDoc(group, {[`typingAt.${ALICE}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(group, {title: "Renamed", updatedAt: serverTimestamp()}));
    await assertSucceeds(updateDoc(group, {backgroundPath: deleteField()}));
  });
});

describe("system messages (member added)", () => {
  const groupId = "group1";
  const systemMessage = {
    senderId: "system",
    type: "memberAdded",
    text: "Alice added Cara",
    addedIds: [CARA],
    actorId: ALICE,
  };
  const listLine = {
    senderId: "system",
    type: "listChange",
    text: "Alice added Milk to Groceries",
    listId: "groceries",
    listTitle: "Groceries",
    actorId: ALICE,
  };

  beforeEach(async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "chats", groupId), {
        ...groupChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
      });
      await setDoc(doc(db, "chats", groupId, "messages", "sys1"), {...systemMessage, createdAt: new Date()});
      await setDoc(doc(db, "chats", groupId, "messages", "list1"), {...listLine, createdAt: new Date()});
      await setDoc(doc(db, "sharedListLines", `${groupId}_groceries`), {lines: {}});
    });
  });

  it("lets members read them, and nobody else", async () => {
    await assertSucceeds(getDoc(doc(authed(CARA, CARA_PHONE), "chats", groupId, "messages", "sys1")));
    await assertFails(getDoc(doc(authed("mallory", "+15555550199"), "chats", groupId, "messages", "sys1")));
  });

  it("denies clients creating one, under any sender", async () => {
    const alice = authed(ALICE, ALICE_PHONE);
    const base = {type: "memberAdded", text: "Bob added Cara", createdAt: serverTimestamp()};
    for (const fields of [
      {...base, senderId: ALICE},
      {...base, senderId: BOB},
      {...base, senderId: "system"},
      {...systemMessage, createdAt: serverTimestamp()},
      {...listLine, createdAt: serverTimestamp()},
      {...listLine, senderId: ALICE, createdAt: serverTimestamp()},
      {...listLine, senderId: ALICE, type: "text", createdAt: serverTimestamp()},
      {...base, senderId: "system", type: "text"},
      {...base, senderId: ALICE, type: "text", actorId: BOB},
    ]) {
      await assertFails(setDoc(doc(alice, "chats", groupId, "messages", "forged"), fields));
    }
  });

  it("denies reacting to, editing or deleting one, even for the member who did the adding", async () => {
    const ref = doc(authed(ALICE, ALICE_PHONE), "chats", groupId, "messages", "sys1");
    await assertFails(updateDoc(ref, {[`reactions.${ALICE}`]: "heart"}));
    await assertFails(updateDoc(ref, {[`readBy.${ALICE}`]: serverTimestamp()}));
    await assertFails(updateDoc(ref, {text: "Bob added Cara"}));
    await assertFails(setDoc(ref, {
      senderId: "system",
      type: "memberAdded",
      createdAt: (await getDoc(ref)).data().createdAt,
      deleted: true,
      deletedAt: serverTimestamp(),
      deletedBy: ALICE,
    }));
    await assertFails(deleteDoc(ref));
  });

  it("denies changing a list line, and the record of whose line is whose", async () => {
    const alice = authed(ALICE, ALICE_PHONE);
    const ref = doc(alice, "chats", groupId, "messages", "list1");
    await assertSucceeds(getDoc(ref));
    await assertFails(updateDoc(ref, {[`reactions.${ALICE}`]: "heart"}));
    await assertFails(updateDoc(ref, {text: "Bob added Milk to Groceries"}));
    await assertFails(deleteDoc(ref));
    await assertFails(setDoc(doc(alice, "chats", groupId, "pins", "list1"), {pinnedBy: ALICE, pinnedAt: serverTimestamp()}));
    const lines = doc(alice, "sharedListLines", `${groupId}_groceries`);
    await assertFails(getDoc(lines));
    await assertFails(setDoc(lines, {lines: {}}));
  });
});

describe("removing a group member", () => {
  const groupId = "group-remove";
  const without = (...gone) => {
    const phones = {[ALICE]: ALICE_PHONE, [BOB]: BOB_PHONE, [CARA]: CARA_PHONE};
    for (const uid of gone) delete phones[uid];
    return {memberIds: Object.keys(phones), memberPhones: phones, updatedAt: serverTimestamp()};
  };
  const group = (db) => doc(db, "chats", groupId);

  beforeEach(async () => {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(group(context.firestore()), {...groupChat(), createdAt: new Date(), updatedAt: new Date()});
      await setDoc(doc(context.firestore(), "chats", groupId, "messages", "m1"), {
        senderId: ALICE, type: "text", text: "Hi", createdAt: new Date(),
      });
    });
  });

  it("lets the creator remove a member, who then loses access", async () => {
    const bob = authed(BOB, BOB_PHONE);
    await assertSucceeds(getDoc(doc(bob, "chats", groupId, "messages", "m1")));
    await assertSucceeds(updateDoc(group(authed(ALICE, ALICE_PHONE)), without(BOB)));
    await assertFails(getDoc(group(bob)));
    await assertFails(getDoc(doc(bob, "chats", groupId, "messages", "m1")));
    await assertFails(updateDoc(group(bob), {title: "Back", updatedAt: serverTimestamp()}));
    await assertSucceeds(getDoc(group(authed(CARA, CARA_PHONE))));
  });

  it("ends the removed member's live listener with permission-denied", async () => {
    const bob = authed(BOB, BOB_PHONE);
    let ready;
    const first = new Promise((resolve) => { ready = resolve; });
    const lost = new Promise((resolve) => {
      onSnapshot(group(bob), () => ready(), (error) => resolve(error.code));
    });
    await first;
    await updateDoc(group(authed(ALICE, ALICE_PHONE)), without(BOB));
    if (await lost !== "permission-denied") throw new Error("expected permission-denied");
  });

  it("denies everyone else, also once the creator has left", async () => {
    const bob = authed(BOB, BOB_PHONE);
    await assertFails(updateDoc(group(bob), without(CARA)));
    await assertFails(updateDoc(group(bob), without(ALICE)));
    await assertFails(updateDoc(group(authed("dana", "+15555550103")), without(CARA)));
    await assertSucceeds(updateDoc(group(authed(ALICE, ALICE_PHONE)), without(ALICE)));
    await assertFails(updateDoc(group(bob), without(ALICE, CARA)));
    await assertFails(updateDoc(group(authed(ALICE, ALICE_PHONE)), without(ALICE, CARA)));
  });

  it("denies removing two at once, swapping, or changing anything else", async () => {
    const alice = authed(ALICE, ALICE_PHONE);
    await assertFails(updateDoc(group(alice), without(BOB, CARA)));
    await assertFails(updateDoc(group(alice), {...without(BOB), title: "New"}));
    await assertFails(updateDoc(group(alice), {...without(BOB), createdBy: CARA}));
    const phones = without(BOB);
    phones.memberPhones[CARA] = "+15555559999";
    await assertFails(updateDoc(group(alice), phones));
    await assertFails(updateDoc(group(alice), {...without(BOB), memberIds: [ALICE, "dana"]}));
  });
});

describe("blocking", () => {
  const dmId = `${ALICE}_${BOB}`;
  const groupId = "group-block";
  const dm = (db) => doc(db, "chats", dmId);
  const dmMessage = (db, id) => doc(db, "chats", dmId, "messages", id);
  const hello = (uid) => ({senderId: uid, type: "text", text: "Hello", createdAt: serverTimestamp()});
  let alice;
  let bob;

  async function block(blocker, blocked) {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "blocks", blocker), {uids: [blocked], updatedAt: new Date()});
      await setDoc(doc(context.firestore(), "blockedBy", blocked), {uids: [blocker], updatedAt: new Date()});
    });
  }

  function send(db, uid, chatId = dmId) {
    const batch = writeBatch(db);
    batch.set(doc(db, "chats", chatId, "messages", `new-${uid}`), hello(uid));
    batch.update(doc(db, "chats", chatId), {
      lastMessageText: "Hello",
      lastMessageSenderId: uid,
      lastMessageAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      [`typingAt.${uid}`]: deleteField(),
    });
    return batch.commit();
  }

  beforeEach(async () => {
    await seedFamily();
    alice = authed(ALICE, ALICE_PHONE);
    bob = authed(BOB, BOB_PHONE);
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      const now = {createdAt: new Date(), updatedAt: new Date()};
      await setDoc(dm(db), {...dmChat(), ...now, lastMessageText: "Rude"});
      await setDoc(doc(db, "chats", groupId), {...groupChat(), ...now});
      await setDoc(dmMessage(db, "a1"), {senderId: ALICE, type: "text", text: "Hi", createdAt: new Date()});
      await setDoc(dmMessage(db, "b1"), {senderId: BOB, type: "text", text: "Rude", createdAt: new Date()});
    });
  });

  it("stops 1:1 messages in both directions until unblocked", async () => {
    await block(ALICE, BOB);
    await assertFails(send(bob, BOB));
    await assertFails(setDoc(dmMessage(bob, "x"), hello(BOB)));
    await assertFails(send(alice, ALICE));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "blocks", ALICE), {uids: [], updatedAt: new Date()});
      await setDoc(doc(context.firestore(), "blockedBy", BOB), {uids: [], updatedAt: new Date()});
    });
    await assertSucceeds(send(bob, BOB));
    await assertSucceeds(send(alice, ALICE));
  });

  it("closes the other ways to put words or pictures in the 1:1 chat", async () => {
    await block(ALICE, BOB);
    await assertFails(updateDoc(dmMessage(bob, "b1"), {text: "Ruder", editedAt: serverTimestamp()}));
    await assertFails(updateDoc(dmMessage(bob, "a1"), {[`reactions.${BOB}`]: "laugh"}));
    await assertFails(updateDoc(dm(bob), {lastMessageText: "Ruder", updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(dm(bob), {backgroundPath: `chats/${dmId}/background/x.jpg`}));
    await assertFails(updateDoc(dm(bob), {threadStyle: "notes"}));
  });

  it("keeps reading, muting, read markers and deleting your own message", async () => {
    await block(ALICE, BOB);
    await assertSucceeds(getDoc(dmMessage(bob, "a1")));
    await assertSucceeds(updateDoc(dm(bob), {[`lastReadAt.${BOB}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(dm(alice), {[`mutedBy.${ALICE}`]: true}));
    await assertSucceeds(updateDoc(dm(alice), {[`markedUnreadAt.${ALICE}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(dm(alice), {[`hiddenAt.${ALICE}`]: serverTimestamp()}));
    const remove = (preview) => {
      const batch = writeBatch(bob);
      batch.update(dmMessage(bob, "b1"), {
        text: deleteField(), deleted: true, deletedAt: serverTimestamp(), deletedBy: BOB,
      });
      batch.update(dm(bob), {lastMessageText: preview, updatedAt: serverTimestamp()});
      return batch.commit();
    };
    await assertFails(remove("Message deleted by you know who"));
    await assertSucceeds(remove("Message deleted"));
  });

  it("stops a blocked person starting a chat with you, and you with them", async () => {
    await block(CARA, BOB);
    const cara = authed(CARA, CARA_PHONE);
    const bobCara = {
      ...dmChat(),
      memberIds: [BOB, CARA],
      memberPhones: {[BOB]: BOB_PHONE, [CARA]: CARA_PHONE},
      dmKey: `${BOB}_${CARA}`,
    };
    await assertFails(setDoc(doc(bob, "chats", `${BOB}_${CARA}`), {...bobCara, createdBy: BOB}));
    await assertFails(setDoc(doc(cara, "chats", `${BOB}_${CARA}`), {...bobCara, createdBy: CARA}));
    // Alice has no part in that block.
    const aliceCara = {
      ...dmChat(),
      memberIds: [ALICE, CARA],
      memberPhones: {[ALICE]: ALICE_PHONE, [CARA]: CARA_PHONE},
      dmKey: `${ALICE}_${CARA}`,
    };
    await assertSucceeds(setDoc(doc(alice, "chats", `${ALICE}_${CARA}`), aliceCara));
  });

  it("leaves shared groups and other people's chats alone", async () => {
    await block(ALICE, BOB);
    await assertSucceeds(send(bob, BOB, groupId));
    await assertSucceeds(send(alice, ALICE, groupId));
    await assertSucceeds(setDoc(doc(authed(CARA, CARA_PHONE), "chats", `${BOB}_${CARA}`), {
      ...dmChat(),
      memberIds: [BOB, CARA],
      memberPhones: {[BOB]: BOB_PHONE, [CARA]: CARA_PHONE},
      dmKey: `${BOB}_${CARA}`,
      createdBy: CARA,
    }));
  });

  it("shows only your own list, and lets no client write any of it", async () => {
    await block(ALICE, BOB);
    await assertSucceeds(getDoc(doc(alice, "blocks", ALICE)));
    await assertSucceeds(getDoc(doc(bob, "blocks", BOB)));
    await assertFails(getDoc(doc(bob, "blocks", ALICE)));
    await assertFails(getDoc(doc(bob, "blockedBy", BOB)));
    for (const [collection, uid] of [["blocks", BOB], ["blockedBy", BOB], ["reports", "r1"], ["config", "reports"]]) {
      await assertFails(setDoc(doc(bob, collection, uid), {uids: []}));
      await assertFails(deleteDoc(doc(bob, collection, uid)));
    }
    await assertFails(getDoc(doc(bob, "reports", "r1")));
    await assertFails(getDoc(doc(bob, "config", "reports")));
  });

  it("fits the rule limits in a full 16-member group, for people with block lists", async () => {
    const ids = [ALICE, ...Array.from({length: 15}, (_, i) => `member${i}`)];
    const mapOf = (list, value) => Object.fromEntries(list.map((id) => [id, value]));
    const full = {
      ...groupChat(),
      createdAt: new Date(),
      updatedAt: new Date(),
      memberIds: ids,
      memberPhones: mapOf(ids, ALICE_PHONE),
      threadStyle: "notes",
      backgroundPath: "chats/full/background/x.jpg",
      backgroundArea: {path: "chats/full/background/x.jpg", x: 0, y: 0, width: 1, height: 0.5},
      lastMessageText: "Hi",
      lastMessageSenderId: ALICE,
      lastMessageAt: new Date(),
      typingAt: mapOf(ids, new Date()),
      lastReadAt: mapOf(ids, new Date()),
      mutedBy: mapOf(ids, false),
      memberDisplayNames: mapOf(ids, "x".repeat(40)),
      markedUnreadAt: mapOf(ids, new Date()),
      hiddenAt: mapOf(ids, new Date()),
    };
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", "full"), full);
    });
    await block(ALICE, "stranger");
    await block("stranger", ALICE);
    const fullChat = doc(alice, "chats", "full");
    await assertSucceeds(send(alice, ALICE, "full"));
    await assertSucceeds(updateDoc(fullChat, {[`mutedBy.${ALICE}`]: true}));
    await assertSucceeds(updateDoc(fullChat, {[`markedUnreadAt.${ALICE}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(fullChat, {[`hiddenAt.${ALICE}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(fullChat, {threadStyle: "compact"}));
    await assertSucceeds(updateDoc(fullChat, {[`memberDisplayNames.${ALICE}`]: "Ali"}));
    await assertSucceeds(updateDoc(fullChat, {backgroundPath: deleteField(), backgroundArea: deleteField()}));
    const fewer = ids.slice(0, 15);
    // Removing two people by naming another one twice.
    const twice = [...ids.slice(0, 14), ids[0]];
    await assertFails(updateDoc(fullChat, {
      memberIds: twice, memberPhones: mapOf(ids.slice(0, 14), ALICE_PHONE), updatedAt: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(fullChat, {
      memberIds: fewer, memberPhones: mapOf(fewer, ALICE_PHONE), updatedAt: serverTimestamp(),
    }));
  });
});

describe("pins", () => {
  const dmId = `${ALICE}_${BOB}`;
  const groupId = "group-1";
  const pin = (uid, extra = {}) => ({pinnedBy: uid, pinnedAt: serverTimestamp(), ...extra});
  const pinRef = (db, id = "a1", chatId = dmId) => doc(db, "chats", chatId, "pins", id);
  const messageRef = (db, id = "a1", chatId = dmId) => doc(db, "chats", chatId, "messages", id);
  const tombstone = (uid) => ({
    text: deleteField(), deleted: true, deletedAt: serverTimestamp(), deletedBy: uid,
  });
  const removeWithPin = (db, uid, id) => {
    const batch = writeBatch(db);
    batch.update(messageRef(db, id), tombstone(uid));
    batch.delete(pinRef(db, id));
    return batch.commit();
  };
  let alice;
  let bob;

  const seedPin = (id, uid = BOB) => testEnv.withSecurityRulesDisabled((context) => (
    setDoc(pinRef(context.firestore(), id), {pinnedBy: uid, pinnedAt: new Date()})
  ));

  beforeEach(async () => {
    alice = authed(ALICE, ALICE_PHONE);
    bob = authed(BOB, BOB_PHONE);
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      const now = {createdAt: new Date(), updatedAt: new Date()};
      await setDoc(doc(db, "chats", dmId), {...dmChat(), ...now});
      await setDoc(doc(db, "chats", groupId), {...groupChat(), ...now});
      const text = (senderId) => ({senderId, type: "text", text: "Gate code 1234", createdAt: new Date()});
      await setDoc(messageRef(db, "a1"), text(ALICE));
      await setDoc(messageRef(db, "b1"), text(BOB));
      await setDoc(messageRef(db, "a1", groupId), text(ALICE));
      await setDoc(messageRef(db, "gone"), {
        senderId: ALICE, type: "text", createdAt: new Date(), deleted: true, deletedAt: new Date(), deletedBy: ALICE,
      });
      await setDoc(messageRef(db, "added", groupId), {
        senderId: "system", type: "memberAdded", text: "Alice added Bob", addedIds: [BOB], createdAt: new Date(),
      });
    });
  });

  it("lets any member pin, pin again, list and unpin any message", async () => {
    await assertSucceeds(setDoc(pinRef(bob), pin(BOB)));
    await assertSucceeds(setDoc(pinRef(alice), pin(ALICE)));
    const listed = await assertSucceeds(getDocs(collection(bob, "chats", dmId, "pins")));
    assert.deepEqual(listed.docs.map((d) => d.id), ["a1"]);
    await assertSucceeds(deleteDoc(pinRef(bob)));
    await assertSucceeds(setDoc(pinRef(bob, "a1", groupId), pin(BOB)));
  });

  it("keeps everyone else out", async () => {
    await seedPin("a1");
    for (const db of [authed(CARA, CARA_PHONE), testEnv.unauthenticatedContext().firestore()]) {
      await assertFails(getDocs(collection(db, "chats", dmId, "pins")));
      await assertFails(setDoc(pinRef(db, "b1"), pin(CARA)));
      await assertFails(deleteDoc(pinRef(db)));
    }
  });

  it("allows only the caller, the server time and nothing else", async () => {
    for (const data of [
      pin(ALICE), pin(BOB, {pinnedAt: new Date(0)}), pin(BOB, {text: "copy"}), {pinnedBy: BOB}, {pinnedAt: serverTimestamp()},
    ]) {
      await assertFails(setDoc(pinRef(bob), data));
    }
  });

  it("denies pinning missing, deleted and system messages", async () => {
    await assertFails(setDoc(pinRef(alice, "nope"), pin(ALICE)));
    await assertFails(setDoc(pinRef(alice, "gone"), pin(ALICE)));
    await assertFails(setDoc(pinRef(alice, "added", groupId), pin(ALICE)));
  });

  it("removes the pin together with the deleted message, pinned or not", async () => {
    await seedPin("a1");
    await assertSucceeds(removeWithPin(alice, ALICE, "a1"));
    assert.equal((await getDoc(pinRef(alice))).exists(), false);
    await assertSucceeds(removeWithPin(bob, BOB, "b1"));
  });

  it("in a blocked 1:1 chat allows only removing the pin of your own deleted message", async () => {
    await seedPin("a1");
    await seedPin("b1");
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      await setDoc(doc(db, "blocks", ALICE), {uids: [BOB], updatedAt: new Date()});
      await setDoc(doc(db, "blockedBy", BOB), {uids: [ALICE], updatedAt: new Date()});
    });
    for (const [db, uid, other] of [[alice, ALICE, "b1"], [bob, BOB, "a1"]]) {
      await assertFails(setDoc(pinRef(db, other), pin(uid)));
      await assertFails(deleteDoc(pinRef(db, other)));
    }
    await assertSucceeds(removeWithPin(bob, BOB, "b1"));
    await assertSucceeds(removeWithPin(alice, ALICE, "a1"));
  });
});

describe("birthdays and events", () => {
  const groupId = "group-1";
  const dmId = `${ALICE}_${BOB}`;
  const DANA = "dana";
  let alice;
  let bob;
  let dana;

  function birthday(uid, extra = {}) {
    return {
      kind: "birthday",
      title: "Grandma",
      date: "02-29",
      timeZone: "America/Denver",
      reminder: "day",
      remindAt: new Date(),
      createdBy: uid,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      ...extra,
    };
  }

  function dinner(uid, extra = {}) {
    return birthday(uid, {kind: "event", title: "Dinner", date: "2027-01-05", time: "18:30", reminder: "hour", ...extra});
  }

  const shared = (db, id = "e1", chatId = groupId) => doc(db, "chats", chatId, "events", id);
  const own = (db, uid, id = "e1") => doc(db, "users", uid, "events", id);

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await seedFamily();
    await seedGroup();
    await seedGroup(withoutPhones(dmChat()), dmId);
    alice = authed(ALICE, ALICE_PHONE);
    bob = authed(BOB, BOB_PHONE);
    dana = authed(DANA, "+15555550103");
  });

  it("lets any member of the chat add, see, change and delete them, and nobody else", async () => {
    await assertSucceeds(setDoc(shared(alice), birthday(ALICE)));
    await assertSucceeds(getDocs(collection(bob, "chats", groupId, "events")));
    await assertSucceeds(updateDoc(shared(bob), {title: "Nana", remindAt: deleteField(), updatedAt: serverTimestamp()}));

    await assertFails(getDocs(collection(dana, "chats", groupId, "events")));
    await assertFails(getDocs(collectionGroup(bob, "events")));
    await assertFails(setDoc(shared(dana, "e2"), birthday(DANA)));
    await assertFails(updateDoc(shared(dana), {title: "x", updatedAt: serverTimestamp()}));
    await assertFails(deleteDoc(shared(dana)));

    await assertSucceeds(deleteDoc(shared(bob)));
  });

  it("keeps private ones private, and none can be added to a deleted account", async () => {
    await assertSucceeds(setDoc(own(alice, ALICE), dinner(ALICE)));
    await assertSucceeds(getDocs(collection(alice, "users", ALICE, "events")));
    await assertSucceeds(updateDoc(own(alice, ALICE), {
      time: deleteField(), reminder: "sameDay", updatedAt: serverTimestamp(),
    }));
    await assertFails(getDoc(own(bob, ALICE)));
    await assertFails(getDocs(collection(bob, "users", ALICE, "events")));
    await assertFails(setDoc(own(bob, ALICE, "e2"), birthday(BOB)));
    await assertFails(deleteDoc(own(bob, ALICE)));
    await assertSucceeds(deleteDoc(own(alice, ALICE)));

    await testEnv.withSecurityRulesDisabled((context) => (
      setDoc(doc(context.firestore(), "deletedAccounts", ALICE), {deletedAt: new Date()})
    ));
    await assertFails(setDoc(own(alice, ALICE), dinner(ALICE)));
  });

  it("lets only the owner change a profile entry and who it's shared with", async () => {
    await assertSucceeds(setDoc(own(alice, ALICE), birthday(ALICE, {sharedWith: []})));
    await assertSucceeds(updateDoc(own(alice, ALICE), {sharedWith: [groupId], updatedAt: serverTimestamp()}));
    await assertFails(getDoc(own(bob, ALICE)));
    await assertFails(updateDoc(own(bob, ALICE), {sharedWith: [dmId], updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(own(alice, ALICE), {sharedWith: groupId, updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(own(alice, ALICE), {
      sharedWith: Array.from({length: 101}, (_, i) => `c${i}`), updatedAt: serverTimestamp(),
    }));
  });

  it("lets members see the copy of a profile entry, but nobody change, delete or forge one", async () => {
    await testEnv.withSecurityRulesDisabled((context) => (
      setDoc(shared(context.firestore(), "copy"), {...birthday(ALICE), profileOwner: ALICE})
    ));
    await assertSucceeds(getDoc(shared(bob, "copy")));
    await assertFails(getDoc(shared(dana, "copy")));
    for (const db of [alice, bob]) {
      await assertFails(updateDoc(shared(db, "copy"), {title: "x", updatedAt: serverTimestamp()}));
      await assertFails(updateDoc(shared(db, "copy"), {profileOwner: deleteField(), updatedAt: serverTimestamp()}));
      await assertFails(deleteDoc(shared(db, "copy")));
    }
    await assertFails(setDoc(shared(bob, "e2"), birthday(BOB, {profileOwner: ALICE})));
    await assertFails(setDoc(shared(bob, "e2"), birthday(BOB, {sharedWith: [groupId]})));
    // Two people deleting the same manual one at once is fine.
    await assertSucceeds(deleteDoc(shared(bob, "gone")));
  });

  it("moves one between a chat and private in one batch", async () => {
    await assertSucceeds(setDoc(own(alice, ALICE), birthday(ALICE)));
    const batch = writeBatch(alice);
    batch.delete(own(alice, ALICE));
    batch.set(shared(alice), birthday(ALICE));
    await assertSucceeds(batch.commit());
  });

  it("rejects malformed ones and a forged or changed creator", async () => {
    for (const [name, bad] of Object.entries({
      "another creator": birthday(BOB),
      "no title": birthday(ALICE, {title: ""}),
      "long title": birthday(ALICE, {title: "x".repeat(81)}),
      "unknown kind": birthday(ALICE, {kind: "party"}),
      "birthday with a year": birthday(ALICE, {date: "1950-02-03"}),
      "birthday with a time": birthday(ALICE, {time: "10:00"}),
      "bad month": birthday(ALICE, {date: "13-01"}),
      "event without a year": dinner(ALICE, {date: "01-05"}),
      "bad time": dinner(ALICE, {time: "24:00"}),
      "hour reminder without a time": birthday(ALICE, {reminder: "hour"}),
      "9 AM reminder with a time": dinner(ALICE, {reminder: "sameDay"}),
      "bad time zone": birthday(ALICE, {timeZone: "a b"}),
      "bad remindAt": birthday(ALICE, {remindAt: "soon"}),
      "client clock": birthday(ALICE, {createdAt: new Date(0)}),
      "extra field": birthday(ALICE, {note: "x"}),
    })) {
      await assert.doesNotReject(assertFails(setDoc(shared(alice), bad)), name);
    }
    await assertSucceeds(setDoc(shared(alice), dinner(ALICE)));
    await assertFails(updateDoc(shared(bob), {createdBy: BOB, updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(shared(bob), {createdAt: serverTimestamp(), updatedAt: serverTimestamp()}));
    await assertFails(updateDoc(shared(bob), {title: "No updatedAt"}));
  });

  it("only lets them be deleted in a blocked 1:1 chat", async () => {
    await assertSucceeds(setDoc(shared(alice, "e1", dmId), birthday(ALICE)));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "blocks", ALICE), {uids: [BOB]});
      await setDoc(doc(context.firestore(), "blockedBy", BOB), {uids: [ALICE]});
    });
    for (const [db, uid] of [[alice, ALICE], [bob, BOB]]) {
      await assertFails(setDoc(shared(db, "e2", dmId), birthday(uid)));
      await assertFails(updateDoc(shared(db, "e1", dmId), {title: "x", updatedAt: serverTimestamp()}));
    }
    await assertSucceeds(deleteDoc(shared(bob, "e1", dmId)));
  });
});

describe("alert sounds", () => {
  const settings = (db, uid = ALICE) => doc(db, "alertSoundSettings", uid);
  let alice;
  let bob;

  beforeEach(() => {
    alice = authed(ALICE, ALICE_PHONE);
    bob = authed(BOB, BOB_PHONE);
  });

  it("lets signed-in users read the catalog, and nobody write it", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "alertSounds", "chime.wav"), {name: "Chime", order: 1, version: "a"});
    });
    await assertSucceeds(getDocs(collection(alice, "alertSounds")));
    await assertFails(getDocs(collection(testEnv.unauthenticatedContext().firestore(), "alertSounds")));
    await assertFails(setDoc(doc(alice, "alertSounds", "x.wav"), {name: "X", order: 1, version: "a"}));
    await assertFails(deleteDoc(doc(alice, "alertSounds", "chime.wav")));
  });

  it("lets people read and change only their own choices", async () => {
    // The merge writes the app does.
    const now = {updatedAt: serverTimestamp()};
    await assertSucceeds(getDoc(settings(alice)));
    await assertSucceeds(setDoc(settings(alice), {chatSounds: {c1: "chime.wav"}, ...now}, {merge: true}));
    await assertSucceeds(setDoc(settings(alice), {defaultSound: "default", ...now}, {merge: true}));
    await assertSucceeds(setDoc(settings(alice), {
      customSounds: {"custom-1.caf": {name: "Dog", createdAt: serverTimestamp()}}, ...now,
    }, {merge: true}));
    await assertSucceeds(setDoc(settings(alice), {
      customSounds: {"custom-1.caf": deleteField()}, chatSounds: {c1: deleteField()},
      defaultSound: deleteField(), ...now,
    }, {merge: true}));
    assert.deepEqual((await getDoc(settings(alice))).data().chatSounds, {});

    await assertSucceeds(setDoc(settings(alice), {
      personSounds: {[BOB]: {background: "chime.wav", foreground: "bell.wav"}}, ...now,
    }, {merge: true}));
    await assertSucceeds(setDoc(settings(alice), {
      chatPersonSounds: {c1: {[BOB]: {background: "default"}}}, ...now,
    }, {merge: true}));
    await assertSucceeds(setDoc(settings(alice), {
      personSounds: {[BOB]: {background: deleteField()}}, ...now,
    }, {merge: true}));
    // Changing one choice keeps the others.
    const saved = (await getDoc(settings(alice))).data();
    assert.deepEqual(saved.personSounds, {[BOB]: {foreground: "bell.wav"}});
    assert.deepEqual(saved.chatPersonSounds, {c1: {[BOB]: {background: "default"}}});
    await assertFails(setDoc(settings(bob), {personSounds: {}, ...now}, {merge: true}));

    await assertFails(getDoc(settings(bob)));
    await assertFails(setDoc(settings(bob), {defaultSound: "chime.wav", ...now}, {merge: true}));
    await assertFails(deleteDoc(settings(bob)));
    await assertFails(getDocs(collection(alice, "alertSoundSettings")));
  });

  it("denies malformed choices, and a deleted account", async () => {
    const now = {updatedAt: serverTimestamp()};
    for (const bad of [
      {defaultSound: "../x.caf", ...now},
      {defaultSound: 3, ...now},
      {chatSounds: "chime.wav", ...now},
      {personSounds: "chime.wav", ...now},
      {chatPersonSounds: ["chime.wav"], ...now},
      {customSounds: Object.fromEntries(Array.from({length: 51}, (_, i) => [`custom-${i}.caf`, {name: "x"}])), ...now},
      {other: 1, ...now},
      {defaultSound: "chime.wav"},
    ]) {
      await assertFails(setDoc(settings(alice), bad));
    }
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "deletedAccounts", ALICE), {deletedAt: new Date()});
    });
    await assertFails(setDoc(settings(alice), {defaultSound: "chime.wav", ...now}));
  });
});

describe("complimentary Yak Yak Plus", () => {
  it("lets people read only their own unlock, and nobody write one", async () => {
    const alice = authed(ALICE, ALICE_PHONE);
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "complimentaryPlus", BOB), {active: true});
    });
    await assertSucceeds(getDoc(doc(alice, "complimentaryPlus", ALICE)));
    await assertSucceeds(getDoc(doc(authed(BOB, BOB_PHONE), "complimentaryPlus", BOB)));
    await assertFails(getDoc(doc(alice, "complimentaryPlus", BOB)));
    await assertFails(getDocs(collection(alice, "complimentaryPlus")));
    await assertFails(setDoc(doc(alice, "complimentaryPlus", ALICE), {active: true}));
    await assertFails(setDoc(doc(authed(BOB, BOB_PHONE), "complimentaryPlus", BOB), {active: false}));
    await assertFails(deleteDoc(doc(authed(BOB, BOB_PHONE), "complimentaryPlus", BOB)));
  });
});

describe("encrypted message text", () => {
  const groupId = "group1";
  const ids = [ALICE, BOB, ...Array.from({length: 14}, (_, i) => `member${i}`)];
  const mapOf = (value) => Object.fromEntries(ids.map((id) => [id, value]));
  // The length of encrypted text whose characters all take `bytes` bytes.
  let nonce = 0;
  const sealed = (characters, bytes = 4) => {
    nonce += 1;
    return `yy1:${Buffer.alloc(characters * bytes + 28, nonce).toString("base64")}`;
  };
  const alice = () => authed(ALICE, ALICE_PHONE);
  const bob = () => authed(BOB, BOB_PHONE);
  const chat = (db) => doc(db, "chats", groupId);
  const message = (db, id = "m1") => doc(db, "chats", groupId, "messages", id);
  const text = (value, extra = {}) => ({
    senderId: ALICE, type: "text", text: value, createdAt: serverTimestamp(), ...extra,
  });

  // The fullest group, so this also covers the expression limit.
  beforeEach(async () => {
    await seedFamily();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(chat(context.firestore()), {
        ...groupChat(),
        createdAt: new Date(),
        updatedAt: new Date(),
        memberIds: ids,
        memberPhones: mapOf(ALICE_PHONE),
        lastMessageText: sealed(280),
        lastMessageSenderId: BOB,
        lastMessageAt: new Date(),
        typingAt: mapOf(new Date()),
        lastReadAt: mapOf(new Date()),
        mutedBy: mapOf(false),
        threadStyle: "notes",
      });
    });
  });

  it("allows sending, reacting, editing and deleting the longest message", async () => {
    const db = alice();
    const send = writeBatch(db);
    send.set(message(db), text(sealed(4000), {
      formatting: "f".repeat(20000), celebration: "invisibleInk", replyTo: "r1", mentions: mapOf("Name"),
    }));
    send.update(chat(db), {
      lastMessageText: sealed(280), lastMessageSenderId: ALICE,
      lastMessageAt: serverTimestamp(), updatedAt: serverTimestamp(), [`typingAt.${ALICE}`]: deleteField(),
    });
    await assertSucceeds(send.commit());
    await assertSucceeds(updateDoc(message(bob()), {
      [`reactions.${BOB}`]: "laugh", [`tapbacks.${BOB}`]: "laugh", [`readBy.${BOB}`]: serverTimestamp(),
    }));
    await assertSucceeds(updateDoc(message(alice()), {text: sealed(4000), editedAt: serverTimestamp()}));
    await assertSucceeds(updateDoc(chat(alice()), {lastMessageText: sealed(280), updatedAt: serverTimestamp()}));
    await assertSucceeds(updateDoc(chat(bob()), {[`lastReadAt.${BOB}`]: serverTimestamp()}));
    await assertSucceeds(updateDoc(chat(bob()), {title: "Renamed", updatedAt: serverTimestamp()}));
    await assertSucceeds(updateDoc(message(alice()), {
      text: deleteField(), formatting: deleteField(), celebration: deleteField(),
      mentions: deleteField(), replyTo: deleteField(),
      reactions: deleteField(), tapbacks: deleteField(), readBy: deleteField(), editedAt: deleteField(),
      deleted: true, deletedAt: serverTimestamp(), deletedBy: ALICE,
    }));
  });

  it("allows the largest encrypted poll, and votes and reactions on it", async () => {
    const poll = {question: sealed(300, 3), options: Array.from({length: 10}, () => sealed(100, 3))};
    await assertSucceeds(setDoc(message(alice()), text(sealed(1400), {
      poll, replyTo: "r1", reactions: {}, tapbacks: {}, readBy: {[ALICE]: serverTimestamp()},
    })));
    await assertSucceeds(updateDoc(message(bob()), {[`votes.${BOB}`]: 9}));
    await assertSucceeds(updateDoc(message(bob()), {[`reactions.${BOB}`]: "laugh"}));
  });

  it("denies long text that isn't encrypted, and encrypted text that is too long", async () => {
    for (const value of ["a".repeat(4001), `yy1:${"-".repeat(5000)}`, sealed(4200)]) {
      await assertFails(setDoc(message(alice()), text(value)));
    }
    for (const lastMessageText of ["a".repeat(281), `yy1:${"-".repeat(300)}`, sealed(320)]) {
      await assertFails(updateDoc(chat(alice()), {lastMessageText, updatedAt: serverTimestamp()}));
    }
  });
});

describe("games", () => {
  // The fullest group, so this also covers the expression limit.
  const ids = Array.from({length: 16}, (_, index) => `member${String(index).padStart(2, "0")}`);
  const [STARTER, PLAYED, JOINED, IDLE] = ids;
  const LEFT = "former";
  const CARD = {id: "g1", kind: "trivia", level: "medium"};
  const as = (uid) => authed(uid, ALICE_PHONE);
  const at = (db, ...path) => doc(db, "chats", "games", ...path);
  const card = (uid) => at(as(uid), "messages", "g1");
  const game = (uid) => at(as(uid), "games", "g1");
  const results = (uid) => at(as(uid), "games", "g1", "results", "current");
  const message = (extra) => ({senderId: PLAYED, type: "text", text: "Hi", createdAt: serverTimestamp(), ...extra});
  const tombstone = (extra) => ({
    text: deleteField(), reactions: deleteField(), tapbacks: deleteField(), readBy: deleteField(),
    deleted: true, deletedAt: serverTimestamp(), deletedBy: STARTER, ...extra,
  });
  const seeded = (write) => testEnv.withSecurityRulesDisabled((context) => write(context.firestore()));

  beforeEach(() => seeded(async (db) => {
    await setDoc(at(db), {
      memberIds: ids, isGroup: true, title: "Games", createdBy: STARTER, createdAt: new Date(), updatedAt: new Date(),
    });
    await setDoc(at(db, "messages", "g1"), {
      senderId: STARTER, type: "text", text: "t".repeat(4000), game: CARD, createdAt: new Date(),
    });
    await setDoc(at(db, "games", "g1"), {
      kind: "trivia", status: "open", playerIds: [PLAYED, JOINED, LEFT], playedIds: [PLAYED, LEFT],
      createdAt: new Date(), finishBy: new Date(),
    });
    await setDoc(at(db, "games", "g1", "results", "current"), {questions: [], scores: {[PLAYED]: 7, [LEFT]: 5}});
    await setDoc(doc(db, "gameSecrets", "games_g1"), {picks: {[PLAYED]: [0]}});
  }));

  it("hides the results of an open game until the reader has played", async () => {
    for (const uid of [STARTER, JOINED, IDLE]) {
      await assertSucceeds(getDoc(game(uid)));
      await assertFails(getDoc(results(uid)));
    }
    await assertSucceeds(getDoc(results(PLAYED)));
    await assertFails(getDocs(collection(as(PLAYED), "chats", "games", "games", "g1", "results")));
    await assertFails(getDoc(at(as(PLAYED), "games", "g1", "results", "other")));
  });

  it("hides the word and the tiles of Daily Word the same way", async () => {
    await seeded(async (db) => {
      await updateDoc(at(db, "messages", "g1"), {game: {id: "g1", kind: "wordGuess"}});
      await updateDoc(at(db, "games", "g1"), {kind: "wordGuess"});
      await setDoc(at(db, "games", "g1", "results", "current"), {word: "apple", patterns: {[PLAYED]: ["ccccc"]}});
      await setDoc(doc(db, "gameSecrets", "games_g1"), {word: "apple", guesses: {[JOINED]: ["paper"]}});
    });
    for (const uid of [STARTER, JOINED, IDLE]) {
      await assertFails(getDoc(results(uid)));
      await assertFails(getDoc(doc(as(uid), "gameSecrets", "games_g1")));
    }
    await assertSucceeds(getDoc(results(PLAYED)));
    await assertFails(updateDoc(results(PLAYED), {word: "paper"}));
    await assertFails(setDoc(at(as(PLAYED), "messages", "forged"), message({game: {id: "forged", kind: "wordGuess"}})));
    await seeded((db) => updateDoc(at(db, "games", "g1"), {status: "finished"}));
    await assertSucceeds(getDoc(results(JOINED)));
  });

  it("shows the results to every member once the game is finished", async () => {
    await seeded((db) => updateDoc(at(db, "games", "g1"), {status: "finished", finishBy: deleteField()}));
    for (const uid of [PLAYED, JOINED, IDLE]) {
      await assertSucceeds(getDoc(results(uid)));
    }
  });

  it("shows people outside the chat nothing, even if they played before leaving", async () => {
    for (const status of ["open", "finished"]) {
      await seeded((db) => updateDoc(at(db, "games", "g1"), {status}));
      for (const uid of [LEFT, "outsider"]) {
        for (const ref of [card(uid), game(uid), results(uid)]) {
          await assertFails(getDoc(ref));
        }
      }
    }
  });

  it("closes the results to everyone as soon as the card is deleted", async () => {
    await assertSucceeds(updateDoc(card(STARTER), tombstone()));
    await assertFails(getDoc(results(PLAYED)));
    await seeded((db) => updateDoc(at(db, "games", "g1"), {status: "finished"}));
    for (const uid of [STARTER, PLAYED, IDLE]) {
      await assertFails(getDoc(results(uid)));
    }
  });

  describe("Doodle Guess", () => {
    const line = (round = 3, stroke = 0, part = 1) => ({round, stroke, part, color: "blue", points: [120, 340, 125, 352]});
    const stroke = (uid, id = "3_0_1") => at(as(uid), "games", "g1", "strokes", id);
    const watching = (uid, of = uid) => at(as(uid), "games", "g1", "watching", of);
    const live = (extra = {}) => seeded((db) => updateDoc(at(db, "games", "g1"), {
      kind: "quickDraw",
      status: "open",
      live: {phase: "drawing", round: 3, rounds: 16, drawerId: PLAYED, endsAt: new Date(Date.now() + 30_000), scores: {}, streaks: {}},
      ...extra,
    }));
    beforeEach(() => live());

    it("lets only the drawer draw and undo, and every member watch", async () => {
      await assertSucceeds(setDoc(stroke(PLAYED), line()));
      for (const uid of [STARTER, IDLE]) {
        await assertSucceeds(getDocs(query(collection(as(uid), "chats", "games", "games", "g1", "strokes"), where("round", "==", 3))));
        await assertFails(setDoc(stroke(uid, "3_1_0"), line(3, 1, 0)));
        await assertFails(deleteDoc(stroke(uid)));
      }
      for (const uid of [LEFT, "outsider"]) {
        await assertFails(getDocs(collection(as(uid), "chats", "games", "games", "g1", "strokes")));
      }
      await assertFails(updateDoc(stroke(PLAYED), {color: "red"}));
      await assertSucceeds(deleteDoc(stroke(PLAYED)));
      // Clearing a full canvas is one batch.
      const db = as(PLAYED);
      const ids = Array.from({length: 60}, (_, part) => `3_2_${part}`);
      const drawing = writeBatch(db);
      ids.forEach((id, part) => drawing.set(at(db, "games", "g1", "strokes", id), line(3, 2, part)));
      await assertSucceeds(drawing.commit());
      const clearing = writeBatch(db);
      ids.forEach((id) => clearing.delete(at(db, "games", "g1", "strokes", id)));
      await assertSucceeds(clearing.commit());
    });

    it("lets only the drawer erase, with a white line that can be undone", async () => {
      const eraser = {...line(3, 1, 0), color: "white"};
      await assertFails(setDoc(stroke(IDLE, "3_1_0"), eraser));
      await assertSucceeds(setDoc(stroke(PLAYED, "3_1_0"), eraser));
      await assertSucceeds(deleteDoc(stroke(PLAYED, "3_1_0")));
    });

    it("takes no strokes of another round, phase or shape", async () => {
      await assertFails(setDoc(stroke(PLAYED, "2_0_1"), line(2)));
      await assertFails(setDoc(stroke(PLAYED, "3_0_2"), line()));
      for (const wrong of [{color: "pink"}, {points: []}, {points: Array(201).fill(1)}, {points: "1,2"}, {uid: PLAYED}, {part: 1.5}, {stroke: -1}]) {
        await assertFails(setDoc(stroke(PLAYED), {...line(), ...wrong}));
      }
      for (const change of [
        {"live.phase": "reveal"}, {status: "finished"}, {"live.endsAt": new Date(Date.now() - 10_000)}, {kind: "trivia"},
      ]) {
        await live();
        await seeded((db) => updateDoc(at(db, "games", "g1"), change));
        await assertFails(setDoc(stroke(PLAYED), line()));
      }
    });

    it("lets people say only for themselves, and now, that they are watching", async () => {
      await assertSucceeds(setDoc(watching(IDLE), {at: serverTimestamp()}));
      await assertSucceeds(setDoc(watching(IDLE), {at: serverTimestamp()}));
      await assertSucceeds(getDocs(collection(as(STARTER), "chats", "games", "games", "g1", "watching")));
      await assertFails(setDoc(watching(STARTER, IDLE), {at: serverTimestamp()}));
      await assertFails(deleteDoc(watching(STARTER, IDLE)));
      await assertFails(setDoc(watching(IDLE), {at: new Date(Date.now() + 3_600_000)}));
      await assertFails(setDoc(watching(IDLE), {at: serverTimestamp(), more: 1}));
      await assertFails(setDoc(watching("outsider"), {at: serverTimestamp()}));
      await assertSucceeds(deleteDoc(watching(IDLE)));
      await live({status: "finished"});
      await assertFails(setDoc(watching(IDLE), {at: serverTimestamp()}));
    });

    describe("voice chat", () => {
      const voice = (uid, of = uid) => at(as(uid), "games", "g1", "voice", of);
      const joining = (extra = {}) => ({session: "s1", joinedAt: serverTimestamp(), at: serverTimestamp(), muted: false, ...extra});
      const signals = (uid) => collection(as(uid), "chats", "games", "games", "g1", "voiceSignals");
      const signal = (uid, id = "x1") => at(as(uid), "games", "g1", "voiceSignals", id);
      const between = {from: STARTER, to: IDLE, fromSession: "s1", toSession: "s2", createdAt: serverTimestamp()};
      const offer = {...between, kind: "offer", sdp: "v=0"};
      const candidate = {...between, kind: "candidate", candidate: "candidate:1 1 udp 1 10.0.0.2 5000 typ host", sdpMid: "0", sdpMLineIndex: 0};

      it("lets people come in, stay, mute, come in again and leave, only for themselves", async () => {
        await assertSucceeds(setDoc(voice(IDLE), joining()));
        await assertSucceeds(updateDoc(voice(IDLE), {at: serverTimestamp()}));
        await assertSucceeds(updateDoc(voice(IDLE), {at: serverTimestamp(), muted: true}));
        await assertFails(updateDoc(voice(IDLE), {at: serverTimestamp(), session: "s2"}));
        await assertFails(updateDoc(voice(IDLE), {at: serverTimestamp(), joinedAt: new Date(0)}));
        await assertFails(updateDoc(voice(IDLE), {muted: false}));
        await assertSucceeds(setDoc(voice(IDLE), joining({session: "s2"})));
        await assertSucceeds(getDocs(collection(as(STARTER), "chats", "games", "games", "g1", "voice")));
        await assertFails(getDocs(collection(as("outsider"), "chats", "games", "games", "g1", "voice")));
        await assertFails(setDoc(voice(STARTER, IDLE), joining()));
        await assertFails(deleteDoc(voice(STARTER, IDLE)));
        await assertFails(setDoc(voice("outsider"), joining()));
        await assertSucceeds(deleteDoc(voice(IDLE)));
        for (const wrong of [{session: ""}, {session: "s".repeat(65)}, {session: 1}, {muted: "no"}, {at: new Date(0)}, {joinedAt: new Date(0)}, {more: 1}]) {
          await assertFails(setDoc(voice(IDLE), joining(wrong)));
        }
      });

      it("lets two people connect, and nobody else see how", async () => {
        await assertSucceeds(setDoc(signal(STARTER), offer));
        await assertSucceeds(setDoc(signal(STARTER, "x2"), candidate));
        await assertSucceeds(getDocs(query(signals(IDLE), where("to", "==", IDLE))));
        await assertSucceeds(getDoc(signal(STARTER)));
        await assertFails(getDocs(signals(IDLE)));
        await assertFails(getDoc(signal(PLAYED)));
        await assertFails(getDocs(query(signals(PLAYED), where("to", "==", IDLE))));
        await assertFails(updateDoc(signal(STARTER), {sdp: "v=1"}));
        await assertFails(deleteDoc(signal(PLAYED)));
        await assertSucceeds(deleteDoc(signal(IDLE)));
        await assertSucceeds(deleteDoc(signal(STARTER, "x2")));
      });

      it("takes only signals of the agreed shape, to someone in the chat", async () => {
        for (const wrong of [
          {from: PLAYED}, {to: STARTER}, {to: "outsider"}, {to: LEFT}, {fromSession: ""}, {toSession: 2}, {kind: "bye"}, {sdp: "v".repeat(20_001)},
          {sdp: null}, {createdAt: new Date(0)}, {candidate: "x"}, {kind: "candidate"},
        ]) {
          await assertFails(setDoc(signal(STARTER), {...offer, ...wrong}));
        }
        for (const wrong of [{candidate: "c".repeat(2001)}, {sdpMid: null}, {sdpMLineIndex: -1}, {sdpMLineIndex: "0"}, {sdp: "v=0"}, {kind: "answer"}]) {
          await assertFails(setDoc(signal(STARTER), {...candidate, ...wrong}));
        }
        await assertSucceeds(setDoc(signal(STARTER), {...offer, kind: "answer"}));
      });

      it("goes on once the game has ended, but only in this kind of game", async () => {
        await live({status: "finished"});
        await assertSucceeds(setDoc(voice(IDLE), joining()));
        await assertSucceeds(setDoc(signal(STARTER), offer));
        await live({kind: "wordBomb"});
        await assertFails(setDoc(voice(IDLE), joining()));
        await assertFails(setDoc(signal(STARTER), offer));
      });
    });

    describe("drafts", () => {
      const draft = (uid, of = uid) => at(as(uid), "games", "g1", "drafts", of);
      const drafts = (uid) => query(collection(as(uid), "chats", "games", "games", "g1", "drafts"), where("round", "==", 3));
      const text = (value = "boa", round = 3) => ({round, text: value});
      beforeEach(() => live({playerIds: [STARTER, PLAYED, IDLE]}));

      it("shows only the drawer what someone types", async () => {
        await assertSucceeds(setDoc(draft(IDLE), text()));
        await assertSucceeds(setDoc(draft(IDLE), text("bo")));
        await assertSucceeds(getDocs(drafts(PLAYED)));
        for (const uid of [STARTER, IDLE, LEFT, "outsider"]) {
          await assertFails(getDocs(drafts(uid)));
          await assertFails(getDoc(draft(uid, IDLE)));
        }
        await seeded((db) => updateDoc(at(db, "games", "g1"), {"live.drawerId": STARTER}));
        await assertFails(getDocs(drafts(PLAYED)));
        await assertSucceeds(getDocs(drafts(STARTER)));
        await seeded((db) => updateDoc(at(db, "games", "g1"), {"live.phase": "reveal"}));
        await assertFails(getDocs(drafts(STARTER)));
      });

      it("takes only a player's own, of the round that is on", async () => {
        await assertFails(setDoc(draft(STARTER, IDLE), text()));
        await assertFails(setDoc(draft(PLAYED), text()));
        await assertFails(setDoc(draft("outsider"), text()));
        for (const wrong of [text("boa", 2), text(""), text("a".repeat(41)), text(1), {round: 3}, {...text(), uid: IDLE}]) {
          await assertFails(setDoc(draft(IDLE), wrong));
        }
        await assertSucceeds(setDoc(draft(IDLE), text("a".repeat(40))));
        for (const change of [
          {"live.phase": "reveal"}, {status: "finished"}, {"live.endsAt": new Date(Date.now() - 10_000)}, {kind: "trivia"},
          {playerIds: [PLAYED]},
        ]) {
          await live({playerIds: [STARTER, PLAYED, IDLE]});
          await seeded((db) => updateDoc(at(db, "games", "g1"), change));
          await assertFails(setDoc(draft(IDLE), text()));
        }
        // Also once the round is over.
        await assertFails(deleteDoc(draft(STARTER, IDLE)));
        await assertSucceeds(deleteDoc(draft(IDLE)));
      });
    });

    it("shows wrong guesses to members, and only the server writes them", async () => {
      const guess = (uid) => at(as(uid), "games", "g1", "guesses", "x1");
      await seeded((db) => setDoc(at(db, "games", "g1", "guesses", "x1"), {round: 3, uid: IDLE, text: "house"}));
      await assertSucceeds(getDoc(guess(STARTER)));
      await assertFails(getDoc(guess("outsider")));
      await assertFails(setDoc(guess(IDLE), {round: 3, uid: IDLE, text: "word"}));
      await assertFails(updateDoc(game(PLAYED), {"live.scores": {[PLAYED]: 999}}));
    });
  });

  it("lets no app create or change a game or its scores", async () => {
    await assertFails(setDoc(at(as(STARTER), "games", "g2"), {kind: "trivia", status: "open", playerIds: [], playedIds: []}));
    await assertFails(updateDoc(game(JOINED), {playedIds: [PLAYED, LEFT, JOINED]}));
    await assertFails(updateDoc(game(STARTER), {status: "finished"}));
    await assertFails(deleteDoc(game(STARTER)));
    await assertFails(updateDoc(results(PLAYED), {[`scores.${PLAYED}`]: 10}));
    await assertFails(setDoc(at(as(PLAYED), "games", "g1", "results", "other"), {scores: {}}));
    await assertFails(deleteDoc(results(PLAYED)));
  });

  it("keeps the server's collections closed", async () => {
    for (const path of [["gameSecrets", "games_g1"], ["triviaQuestions", "q1"], ["config", "trivia"],
      ["triviaHistory", "games"], ["wordGuessHistory", "games"], ["gemBlitzHistory", "games"], ["wordHuntHistory", "games"], ["linksHistory", "games"], ["sprint2048History", "games"], ["sudokuMiniHistory", "games"], ["wordBombHistory", "games"], ["quickDrawHistory", "games"],
      ["gameRateLimits", PLAYED]]) {
      await seeded((db) => setDoc(doc(db, ...path), {placeholder: true}));
      await assertFails(getDoc(doc(as(PLAYED), ...path)));
      await assertFails(setDoc(doc(as(PLAYED), ...path), {placeholder: false}));
    }
  });

  it("lets anyone signed in read how many questions there are, and nobody change it", async () => {
    const counts = {easy: 10, medium: 10, hard: 10};
    const status = (db, id = "trivia") => doc(db, "gameStatus", id);
    await assertSucceeds(getDoc(status(as("outsider"))));
    await seeded(async (db) => {
      await setDoc(status(db), counts);
      await setDoc(status(db, "other"), counts);
    });
    await assertSucceeds(getDoc(status(as("outsider"))));
    await assertFails(getDoc(status(testEnv.unauthenticatedContext().firestore())));
    await assertFails(getDoc(status(as(PLAYED), "other")));
    await assertFails(getDocs(collection(as(PLAYED), "gameStatus")));
    await assertFails(setDoc(status(as(PLAYED)), counts));
    await assertFails(updateDoc(status(as(PLAYED)), {easy: 0}));
    await assertFails(deleteDoc(status(as(PLAYED))));
  });

  it("refuses a game card written by an app", async () => {
    for (const text of ["Hi", "t".repeat(4000)]) {
      await assertFails(setDoc(at(as(PLAYED), "messages", "forged"), message({text, game: CARD})));
      await assertSucceeds(setDoc(at(as(PLAYED), "messages", `plain${text.length}`), message({text})));
    }
  });

  it("refuses editing a card and changing its game, for the starter and for others", async () => {
    await seeded((db) => updateDoc(at(db, "messages", "g1"), {text: "Short"}));
    for (const uid of [STARTER, PLAYED]) {
      for (const change of [{text: "New", editedAt: serverTimestamp()}, {game: {...CARD, id: "g2"}}, {game: {...CARD, level: "easy"}}, {game: deleteField()}]) {
        await assertFails(updateDoc(card(uid), change));
      }
    }
  });

  it("lets only the starter delete a card, with its game cleared or left as it was", async () => {
    await assertFails(updateDoc(card(PLAYED), tombstone({deletedBy: PLAYED})));
    await assertFails(updateDoc(card(STARTER), tombstone({game: {...CARD, id: "g2"}})));
    await assertSucceeds(updateDoc(card(STARTER), tombstone()));
    await seeded((db) => setDoc(at(db, "messages", "g1"), {
      senderId: STARTER, type: "text", text: "Short", game: CARD, createdAt: new Date(),
    }));
    await assertSucceeds(updateDoc(card(STARTER), tombstone({game: deleteField()})));
  });

  it("allows reactions, read marks and pins on a card (expression limit)", async () => {
    const full = Object.fromEntries(ids.map((uid) => [uid, "laugh"]));
    await seeded((db) => updateDoc(at(db, "messages", "g1"), {reactions: full, tapbacks: full}));
    await assertSucceeds(updateDoc(card(IDLE), {
      [`reactions.${IDLE}`]: "heart", [`tapbacks.${IDLE}`]: "heart", [`readBy.${IDLE}`]: serverTimestamp(),
    }));
    await assertSucceeds(setDoc(at(as(IDLE), "pins", "g1"), {pinnedBy: IDLE, pinnedAt: serverTimestamp()}));
  });

  it("still creates the largest messages, and refuses editedAt and votes (expression limit)", async () => {
    const sealed = (bytes) => `yy1:${Buffer.alloc(bytes + 28, 1).toString("base64")}`;
    const filled = {
      replyTo: "r1", mentions: Object.fromEntries(ids.map((uid) => [uid, "Name"])),
      reactions: {}, tapbacks: {}, readBy: {[PLAYED]: serverTimestamp()},
    };
    const styled = {formatting: "f".repeat(20000), celebration: "invisibleInk"};
    const options = Array.from({length: 10}, (_, index) => String(index).repeat(100));
    const messages = {
      plain: {text: "t".repeat(4000), ...styled},
      sealed: {text: sealed(16000), ...styled},
      poll: {text: "t".repeat(4000), poll: {question: "q".repeat(300), options}},
      sealedPoll: {text: sealed(16000), poll: {
        question: sealed(900), options: Array.from({length: 10}, (_, index) => `yy1:${String(index).repeat(436)}`),
      }},
    };
    for (const [id, fields] of Object.entries(messages)) {
      const ref = at(as(PLAYED), "messages", id);
      await assertFails(setDoc(ref, message({...filled, ...fields, editedAt: serverTimestamp()})));
      await assertFails(setDoc(ref, message({...filled, ...fields, votes: {}})));
      await assertSucceeds(setDoc(ref, message({...filled, ...fields})));
    }
  });
});
