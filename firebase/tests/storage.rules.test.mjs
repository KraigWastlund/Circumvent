import {readFileSync} from "node:fs";
import {dirname, resolve} from "node:path";
import {fileURLToPath} from "node:url";
import {after, before, beforeEach, describe, it} from "node:test";
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from "@firebase/rules-unit-testing";
import {doc, setDoc} from "firebase/firestore";
import {
  deleteObject,
  getBytes,
  ref,
  uploadBytes,
} from "firebase/storage";

// Storage rules read chat membership from Firestore, so both emulators must run
// under the same project. `emulators:exec` exports GCLOUD_PROJECT for us.
const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = process.env.GCLOUD_PROJECT || "demo-circumvent";
const ALICE = "alice";
const BOB = "bob";
const CARA = "cara";
const DM = `${ALICE}_${BOB}`;
const GROUP = "group-1";
const MB = 1024 * 1024;

/** @type {import('@firebase/rules-unit-testing').RulesTestEnvironment} */
let testEnv;

function storageFor(uid) {
  return testEnv.authenticatedContext(uid).storage();
}

function bytes(size) {
  return new Uint8Array(size);
}

const JPEG = {contentType: "image/jpeg"};
const GIF = {contentType: "image/gif"};
const MP4 = {contentType: "video/mp4"};
const M4A = {contentType: "audio/mp4"};

async function seedChats() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await setDoc(doc(db, "chats", DM), {
      memberIds: [ALICE, BOB],
      memberPhones: {[ALICE]: "+15555550100", [BOB]: "+15555550101"},
      isGroup: false,
      dmKey: DM,
      createdBy: ALICE,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
    await setDoc(doc(db, "chats", GROUP), {
      memberIds: [ALICE, BOB, CARA],
      memberPhones: {
        [ALICE]: "+15555550100",
        [BOB]: "+15555550101",
        [CARA]: "+15555550102",
      },
      isGroup: true,
      title: "Family",
      createdBy: ALICE,
      createdAt: new Date(),
      updatedAt: new Date(),
    });
  });
}

// Media objects are named after their message (`{messageId}.jpg`, `{messageId}_thumb.jpg`),
// and reads require that message to exist and not be deleted.
async function seedMessage(chatId, messageId, sender, extra = {}) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await setDoc(doc(context.firestore(), "chats", chatId, "messages", messageId), {
      senderId: sender,
      type: "image",
      mediaPath: `chats/${chatId}/media/${sender}/${messageId}.jpg`,
      thumbnailPath: `chats/${chatId}/media/${sender}/${messageId}_thumb.jpg`,
      createdAt: new Date(),
      ...extra,
    });
  });
}

async function seedObject(path, data, metadata) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await uploadBytes(ref(context.storage(), path), data, metadata);
  });
}

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      rules: readFileSync(resolve(__dirname, "../firestore.rules"), "utf8"),
      host: "127.0.0.1",
      port: 8080,
    },
    storage: {
      rules: readFileSync(resolve(__dirname, "../storage.rules"), "utf8"),
      host: "127.0.0.1",
      port: 9199,
    },
  });
});

beforeEach(async () => {
  await testEnv.clearFirestore();
  await testEnv.clearStorage();
  await seedChats();
});

after(async () => {
  await testEnv.cleanup();
});

describe("chat media uploads", () => {
  it("lets a member upload a JPEG and MP4 into their own folder", async () => {
    const alice = storageFor(ALICE);
    await assertSucceeds(uploadBytes(ref(alice, `chats/${DM}/media/${ALICE}/m1.jpg`), bytes(1024), JPEG));
    await assertSucceeds(uploadBytes(ref(alice, `chats/${DM}/media/${ALICE}/m1_thumb.jpg`), bytes(512), JPEG));
    await assertSucceeds(uploadBytes(ref(alice, `chats/${DM}/media/${ALICE}/m2.mp4`), bytes(4096), MP4));
    const cara = storageFor(CARA);
    await assertSucceeds(uploadBytes(ref(cara, `chats/${GROUP}/media/${CARA}/m3.jpg`), bytes(1024), JPEG));
  });

  it("lets a member upload an animated GIF, which members read until the message is deleted", async () => {
    const alice = storageFor(ALICE);
    const path = `chats/${DM}/media/${ALICE}/g1.gif`;
    await assertSucceeds(uploadBytes(ref(alice, path), bytes(1024), GIF));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/media/${ALICE}/big.gif`), bytes(15 * MB), GIF));
    await assertFails(uploadBytes(ref(storageFor(BOB), path), bytes(1024), GIF));
    await seedMessage(DM, "g1", ALICE, {mediaPath: path});
    await assertSucceeds(getBytes(ref(storageFor(BOB), path)));
    await assertFails(getBytes(ref(storageFor(CARA), path)));
    await assertFails(uploadBytes(ref(alice, path), bytes(1024), GIF));
    await seedMessage(DM, "g1", ALICE, {mediaPath: path, deleted: true});
    await assertFails(getBytes(ref(storageFor(BOB), path)));
  });

  it("lets the owner overwrite an object to retry an upload", async () => {
    const alice = storageFor(ALICE);
    const target = ref(alice, `chats/${DM}/media/${ALICE}/retry.jpg`);
    await assertSucceeds(uploadBytes(target, bytes(100), JPEG));
    await assertSucceeds(uploadBytes(target, bytes(200), JPEG));
  });

  it("denies replacing the photo or thumbnail of a sent message, also after deleting it", async () => {
    await seedMessage(DM, "sent", ALICE);
    const alice = storageFor(ALICE);
    for (const name of ["sent.jpg", "sent_thumb.jpg"]) {
      const path = `chats/${DM}/media/${ALICE}/${name}`;
      await seedObject(path, bytes(64), JPEG);
      await assertFails(uploadBytes(ref(alice, path), bytes(100), JPEG));
      await assertSucceeds(deleteObject(ref(alice, path)));
      await assertFails(uploadBytes(ref(alice, path), bytes(100), JPEG));
    }
  });

  it("denies non-members and unauthenticated uploads", async () => {
    const cara = storageFor(CARA);
    await assertFails(uploadBytes(ref(cara, `chats/${DM}/media/${CARA}/m1.jpg`), bytes(1024), JPEG));
    const anon = testEnv.unauthenticatedContext().storage();
    await assertFails(uploadBytes(ref(anon, `chats/${DM}/media/${ALICE}/m1.jpg`), bytes(1024), JPEG));
  });

  it("denies uploads into another member's folder", async () => {
    const bob = storageFor(BOB);
    await assertFails(uploadBytes(ref(bob, `chats/${DM}/media/${ALICE}/m1.jpg`), bytes(1024), JPEG));
  });

  it("denies uploads to a chat that does not exist", async () => {
    const alice = storageFor(ALICE);
    await assertFails(uploadBytes(ref(alice, `chats/missing/media/${ALICE}/m1.jpg`), bytes(1024), JPEG));
  });

  it("denies wrong content types and mismatched extensions", async () => {
    const alice = storageFor(ALICE);
    const base = `chats/${DM}/media/${ALICE}`;
    await assertFails(uploadBytes(ref(alice, `${base}/a.jpg`), bytes(100), {contentType: "image/png"}));
    await assertFails(uploadBytes(ref(alice, `${base}/b.jpg`), bytes(100), {contentType: "image/gif"}));
    await assertFails(uploadBytes(ref(alice, `${base}/c.mp4`), bytes(100), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/d.jpg`), bytes(100), MP4));
    await assertFails(uploadBytes(ref(alice, `${base}/e.gif`), bytes(100), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/f.html`), bytes(100), {contentType: "text/html"}));
    await assertFails(uploadBytes(ref(alice, `${base}/g.bin`), bytes(100), {contentType: "application/octet-stream"}));
  });

  it("denies oversize and empty uploads", async () => {
    const alice = storageFor(ALICE);
    const base = `chats/${DM}/media/${ALICE}`;
    await assertSucceeds(uploadBytes(ref(alice, `${base}/max.jpg`), bytes(15 * MB - 1), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/big.jpg`), bytes(15 * MB), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/big.mp4`), bytes(50 * MB), MP4));
    await assertFails(uploadBytes(ref(alice, `${base}/empty.jpg`), bytes(0), JPEG));
  });

  it("denies writes outside the chats/{chatId}/media/{uid}/{file} layout", async () => {
    const alice = storageFor(ALICE);
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/media/m1.jpg`), bytes(100), JPEG));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/media/${ALICE}/nested/m1.jpg`), bytes(100), JPEG));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/other/${ALICE}/m1.jpg`), bytes(100), JPEG));
    await assertFails(uploadBytes(ref(alice, `users/${ALICE}/avatar.jpg`), bytes(100), JPEG));
  });
});

describe("chat media reads and deletes", () => {
  const path = `chats/${DM}/media/${ALICE}/m1.jpg`;

  it("lets members read and denies non-members", async () => {
    await seedMessage(DM, "m1", ALICE);
    await seedObject(path, bytes(64), JPEG);
    await assertSucceeds(getBytes(ref(storageFor(BOB), path)));
    await assertSucceeds(getBytes(ref(storageFor(ALICE), path)));
    await assertFails(getBytes(ref(storageFor(CARA), path)));
    await assertFails(getBytes(ref(testEnv.unauthenticatedContext().storage(), path)));
  });

  it("lets only the uploader delete their object", async () => {
    await seedObject(path, bytes(64), JPEG);
    await assertFails(deleteObject(ref(storageFor(BOB), path)));
    await assertFails(deleteObject(ref(storageFor(CARA), path)));
    await assertSucceeds(deleteObject(ref(storageFor(ALICE), path)));
  });

  it("stops a member who left the group from reading media", async () => {
    const groupPath = `chats/${GROUP}/media/${ALICE}/g1.jpg`;
    await seedMessage(GROUP, "g1", ALICE);
    await seedObject(groupPath, bytes(64), JPEG);
    await assertSucceeds(getBytes(ref(storageFor(CARA), groupPath)));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", GROUP), {
        memberIds: [ALICE, BOB],
        memberPhones: {[ALICE]: "+15555550100", [BOB]: "+15555550101"},
        isGroup: true,
        title: "Family",
        createdBy: ALICE,
        createdAt: new Date(),
        updatedAt: new Date(),
      });
    });
    await assertFails(getBytes(ref(storageFor(CARA), groupPath)));
  });
});

describe("deleted-for-everyone media", () => {
  const photo = `chats/${DM}/media/${ALICE}/m9.jpg`;
  const thumb = `chats/${DM}/media/${ALICE}/m9_thumb.jpg`;
  const video = `chats/${DM}/media/${ALICE}/v9.mp4`;

  it("lets members read photo, thumbnail and video of a live message", async () => {
    await seedMessage(DM, "m9", ALICE);
    await seedMessage(DM, "v9", ALICE, {type: "video", mediaPath: video});
    await seedObject(photo, bytes(64), JPEG);
    await seedObject(thumb, bytes(32), JPEG);
    await seedObject(video, bytes(128), MP4);
    await assertSucceeds(getBytes(ref(storageFor(BOB), photo)));
    await assertSucceeds(getBytes(ref(storageFor(BOB), thumb)));
    await assertSucceeds(getBytes(ref(storageFor(BOB), video)));
  });

  it("denies reading media once its message is deleted, even if the objects remain", async () => {
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", DM, "messages", "m9"), {
        senderId: ALICE,
        type: "image",
        createdAt: new Date(),
        deleted: true,
        deletedAt: new Date(),
        deletedBy: ALICE,
      });
    });
    await seedObject(photo, bytes(64), JPEG);
    await seedObject(thumb, bytes(32), JPEG);
    await assertFails(getBytes(ref(storageFor(BOB), photo)));
    await assertFails(getBytes(ref(storageFor(BOB), thumb)));
    await assertFails(getBytes(ref(storageFor(ALICE), photo)));
  });

  it("denies reading media that has no message document", async () => {
    await seedObject(photo, bytes(64), JPEG);
    await assertFails(getBytes(ref(storageFor(BOB), photo)));
  });

  it("lets the sender delete the photo and thumbnail of their deleted message", async () => {
    await seedMessage(DM, "m9", ALICE, {deleted: true, deletedAt: new Date(), deletedBy: ALICE});
    await seedObject(photo, bytes(64), JPEG);
    await seedObject(thumb, bytes(32), JPEG);
    await assertFails(deleteObject(ref(storageFor(BOB), photo)));
    await assertSucceeds(deleteObject(ref(storageFor(ALICE), photo)));
    await assertSucceeds(deleteObject(ref(storageFor(ALICE), thumb)));
  });

  it("still lets the sender upload before the message document exists", async () => {
    await assertSucceeds(uploadBytes(ref(storageFor(ALICE), thumb), bytes(32), JPEG));
    await assertSucceeds(uploadBytes(ref(storageFor(ALICE), photo), bytes(64), JPEG));
  });
});

describe("voice messages", () => {
  const voice = `chats/${DM}/media/${ALICE}/a1.m4a`;

  it("lets a member upload an .m4a voice message into their own folder", async () => {
    const alice = storageFor(ALICE);
    const base = `chats/${DM}/media/${ALICE}`;
    await assertSucceeds(uploadBytes(ref(alice, `${base}/a1.m4a`), bytes(2048), M4A));
    await assertSucceeds(uploadBytes(ref(alice, `${base}/a2.m4a`), bytes(2048), {contentType: "audio/m4a"}));
    await assertSucceeds(uploadBytes(ref(alice, `${base}/a3.m4a`), bytes(2048), {contentType: "audio/x-m4a"}));
    await assertSucceeds(uploadBytes(ref(alice, `${base}/max.m4a`), bytes(10 * MB - 1), M4A));
  });

  it("denies oversize, empty, mistyped, and misplaced voice uploads", async () => {
    const alice = storageFor(ALICE);
    const base = `chats/${DM}/media/${ALICE}`;
    await assertFails(uploadBytes(ref(alice, `${base}/big.m4a`), bytes(10 * MB), M4A));
    await assertFails(uploadBytes(ref(alice, `${base}/empty.m4a`), bytes(0), M4A));
    await assertFails(uploadBytes(ref(alice, `${base}/wrong.m4a`), bytes(100), MP4));
    await assertFails(uploadBytes(ref(alice, `${base}/wrong.m4a`), bytes(100), {contentType: "audio/mpeg"}));
    await assertFails(uploadBytes(ref(alice, `${base}/wrong.mp3`), bytes(100), {contentType: "audio/mpeg"}));
    await assertFails(uploadBytes(ref(alice, `${base}/wrong.mp4`), bytes(100), M4A));
    await assertFails(uploadBytes(ref(storageFor(BOB), voice), bytes(100), M4A));
    await assertFails(uploadBytes(ref(storageFor(CARA), `chats/${DM}/media/${CARA}/a1.m4a`), bytes(100), M4A));
  });

  it("lets members play a live voice message and nobody play a deleted one", async () => {
    await seedMessage(DM, "a1", ALICE, {type: "audio", mediaPath: voice, thumbnailPath: null});
    await seedObject(voice, bytes(256), M4A);
    await assertSucceeds(getBytes(ref(storageFor(BOB), voice)));
    await assertFails(getBytes(ref(storageFor(CARA), voice)));
    await testEnv.withSecurityRulesDisabled(async (context) => {
      await setDoc(doc(context.firestore(), "chats", DM, "messages", "a1"), {
        senderId: ALICE,
        type: "audio",
        createdAt: new Date(),
        deleted: true,
        deletedAt: new Date(),
        deletedBy: ALICE,
      });
    });
    await assertFails(getBytes(ref(storageFor(BOB), voice)));
    await assertFails(getBytes(ref(storageFor(ALICE), voice)));
    await assertFails(deleteObject(ref(storageFor(BOB), voice)));
    await assertSucceeds(deleteObject(ref(storageFor(ALICE), voice)));
  });
});

describe("profile photos", () => {
  const alicePhoto = `profilePhotos/${ALICE}/a1b2c3.jpg`;

  it("lets the owner upload, overwrite, and delete their own JPEG", async () => {
    const alice = storageFor(ALICE);
    await assertSucceeds(uploadBytes(ref(alice, alicePhoto), bytes(50 * 1024), JPEG));
    await assertSucceeds(uploadBytes(ref(alice, alicePhoto), bytes(60 * 1024), JPEG));
    await assertSucceeds(deleteObject(ref(alice, alicePhoto)));
  });

  it("denies writing or deleting another user's photo", async () => {
    await assertFails(uploadBytes(ref(storageFor(BOB), alicePhoto), bytes(1024), JPEG));
    await seedObject(alicePhoto, bytes(64), JPEG);
    await assertFails(deleteObject(ref(storageFor(BOB), alicePhoto)));
    const anon = testEnv.unauthenticatedContext().storage();
    await assertFails(uploadBytes(ref(anon, alicePhoto), bytes(1024), JPEG));
  });

  it("enforces JPEG content type, file name, and the 2 MB cap", async () => {
    const alice = storageFor(ALICE);
    const base = `profilePhotos/${ALICE}`;
    await assertSucceeds(uploadBytes(ref(alice, `${base}/max.jpg`), bytes(2 * MB - 1), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/big.jpg`), bytes(2 * MB), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/empty.jpg`), bytes(0), JPEG));
    await assertFails(uploadBytes(ref(alice, `${base}/a.jpg`), bytes(100), {contentType: "image/png"}));
    await assertFails(uploadBytes(ref(alice, `${base}/a.png`), bytes(100), {contentType: "image/png"}));
    await assertFails(uploadBytes(ref(alice, `${base}/nested/a.jpg`), bytes(100), JPEG));
    await assertFails(uploadBytes(ref(alice, `profilePhotos/a.jpg`), bytes(100), JPEG));
  });

  it("lets any signed-in user read, but not anonymous users", async () => {
    await seedObject(alicePhoto, bytes(64), JPEG);
    await assertSucceeds(getBytes(ref(storageFor(CARA), alicePhoto)));
    await assertSucceeds(getBytes(ref(storageFor(ALICE), alicePhoto)));
    await assertFails(getBytes(ref(testEnv.unauthenticatedContext().storage(), alicePhoto)));
  });
});

describe("chat backgrounds", () => {
  const path = `chats/${DM}/background/bg-1.jpg`;

  it("lets any member upload, read and delete, whoever set it", async () => {
    await assertSucceeds(uploadBytes(ref(storageFor(ALICE), path), bytes(1024), JPEG));
    await assertSucceeds(getBytes(ref(storageFor(BOB), path)));
    await assertSucceeds(deleteObject(ref(storageFor(BOB), path)));
  });

  it("denies non-members and signed-out users", async () => {
    await seedObject(path, bytes(1024), JPEG);
    for (const storage of [storageFor(CARA), testEnv.unauthenticatedContext().storage()]) {
      await assertFails(getBytes(ref(storage, path)));
      await assertFails(deleteObject(ref(storage, path)));
      await assertFails(uploadBytes(ref(storage, `chats/${DM}/background/bg-2.jpg`), bytes(1024), JPEG));
    }
  });

  it("denies overwriting, other file types, empty and oversized files", async () => {
    await seedObject(path, bytes(1024), JPEG);
    const alice = storageFor(ALICE);
    await assertFails(uploadBytes(ref(alice, path), bytes(1024), JPEG));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/background/a.jpg`), bytes(1024), MP4));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/background/a.mp4`), bytes(1024), MP4));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/background/a.jpg`), bytes(0), JPEG));
    await assertFails(uploadBytes(ref(alice, `chats/${DM}/background/a.jpg`), bytes(15 * MB), JPEG));
  });
});

describe("alert sounds", () => {
  const CAF = {contentType: "audio/x-caf"};
  const mine = `customAlertSounds/${ALICE}/custom-1.caf`;

  it("lets signed-in users read the catalog, and nobody write it", async () => {
    await seedObject("alertSounds/chime.wav", bytes(64), {contentType: "audio/wav"});
    await assertSucceeds(getBytes(ref(storageFor(BOB), "alertSounds/chime.wav")));
    await assertFails(getBytes(ref(testEnv.unauthenticatedContext().storage(), "alertSounds/chime.wav")));
    await assertFails(uploadBytes(ref(storageFor(BOB), "alertSounds/new.caf"), bytes(64), CAF));
    await assertFails(deleteObject(ref(storageFor(BOB), "alertSounds/chime.wav")));
  });

  it("keeps custom sounds private to the person who made them", async () => {
    await assertSucceeds(uploadBytes(ref(storageFor(ALICE), mine), bytes(64), CAF));
    await assertSucceeds(getBytes(ref(storageFor(ALICE), mine)));
    for (const storage of [storageFor(BOB), testEnv.unauthenticatedContext().storage()]) {
      await assertFails(getBytes(ref(storage, mine)));
      await assertFails(uploadBytes(ref(storage, mine), bytes(64), CAF));
      await assertFails(deleteObject(ref(storage, mine)));
    }
    await assertSucceeds(deleteObject(ref(storageFor(ALICE), mine)));
  });

  it("denies other names, types and sizes", async () => {
    const alice = storageFor(ALICE);
    await assertFails(uploadBytes(ref(alice, `customAlertSounds/${ALICE}/chime.caf`), bytes(64), CAF));
    await assertFails(uploadBytes(ref(alice, `customAlertSounds/${ALICE}/custom-1.mp3`), bytes(64), CAF));
    await assertFails(uploadBytes(ref(alice, mine), bytes(64), M4A));
    await assertFails(uploadBytes(ref(alice, mine), bytes(0), CAF));
    await assertFails(uploadBytes(ref(alice, mine), bytes(5 * MB), CAF));
  });
});
