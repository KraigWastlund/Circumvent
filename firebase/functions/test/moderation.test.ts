import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {
  handleReportUser,
  handleSetUserBlocked,
  MAX_BLOCKED_PEOPLE,
  MAX_REPORT_NOTE_LENGTH,
  reportMediaPaths,
  reportNotification,
  reportNotifyUids,
  type BlockDeps,
  type ReportDeps,
  type ReportDocument,
} from "../src/moderation";

async function rejectsWithCode(promise: Promise<unknown>, code: string): Promise<void> {
  await assert.rejects(promise, (error: unknown) => {
    assert.ok(error instanceof HttpsError);
    assert.equal(error.code, code);
    return true;
  });
}

const me = {uid: "me"};

function blockStore(initial: Record<string, string[]> = {}) {
  const lists: Record<string, string[]> = {...initial};
  const deps: BlockDeps = {
    runTransaction: (fn) => fn({
      userExists: async (uid) => ["me", "bob", "cara"].includes(uid),
      getList: async (collection, uid) => {
        const uids = lists[`${collection}/${uid}`];
        return uids ? {uids} : undefined;
      },
      setList: (collection, uid, uids) => {
        lists[`${collection}/${uid}`] = uids;
      },
    }),
  };
  return {lists, deps};
}

describe("setUserBlocked handler", () => {
  it("blocks and unblocks in both lists, keeping other entries", async () => {
    const {lists, deps} = blockStore({"blocks/me": ["cara"], "blockedBy/bob": ["cara"]});
    assert.deepEqual(
      await handleSetUserBlocked({auth: me, data: {uid: "bob", blocked: true}}, deps),
      {uid: "bob", blocked: true},
    );
    assert.deepEqual(lists, {"blocks/me": ["cara", "bob"], "blockedBy/bob": ["cara", "me"]});

    // Repeating it changes nothing.
    await handleSetUserBlocked({auth: me, data: {uid: "bob", blocked: true}}, deps);
    assert.deepEqual(lists, {"blocks/me": ["cara", "bob"], "blockedBy/bob": ["cara", "me"]});

    await handleSetUserBlocked({auth: me, data: {uid: "bob", blocked: false}}, deps);
    assert.deepEqual(lists, {"blocks/me": ["cara"], "blockedBy/bob": ["cara"]});
  });

  it("lets someone unblock an account that no longer exists, but not block one", async () => {
    const {lists, deps} = blockStore({"blocks/me": ["ghost"], "blockedBy/ghost": ["me"]});
    await handleSetUserBlocked({auth: me, data: {uid: "ghost", blocked: false}}, deps);
    assert.deepEqual(lists, {"blocks/me": [], "blockedBy/ghost": []});
    await rejectsWithCode(
      handleSetUserBlocked({auth: me, data: {uid: "ghost", blocked: true}}, deps),
      "not-found",
    );
  });

  it("rejects signed-out callers, bad input, blocking yourself, and too many", async () => {
    const {lists, deps} = blockStore();
    await rejectsWithCode(handleSetUserBlocked({data: {uid: "bob", blocked: true}}, deps), "unauthenticated");
    for (const data of [undefined, {}, {uid: "bob"}, {uid: "a/b", blocked: true}, {uid: "bob", blocked: "yes"}, {uid: "me", blocked: true}]) {
      await rejectsWithCode(handleSetUserBlocked({auth: me, data}, deps), "invalid-argument");
    }
    assert.deepEqual(lists, {});

    const full = blockStore({"blocks/me": Array.from({length: MAX_BLOCKED_PEOPLE}, (_, i) => `u${i}`)});
    await rejectsWithCode(
      handleSetUserBlocked({auth: me, data: {uid: "bob", blocked: true}}, full.deps),
      "failed-precondition",
    );
  });
});

function reportStore(quota = true) {
  const saved: ReportDocument[] = [];
  const deps: ReportDeps = {
    consumeReportQuota: async () => quota,
    getChat: async (chatId) => ({
      g: {isGroup: true, title: "Family", memberIds: ["me", "bob"], memberPhones: {}},
      other: {isGroup: true, memberIds: ["bob", "cara"]},
    } as Record<string, Record<string, unknown>>)[chatId],
    getMessage: async (_chatId, messageId) => ({
      m1: {senderId: "bob", type: "text", text: "Rude", createdAt: 1, reactions: {me: "heart"}},
      gone: {senderId: "cara", type: "image", mediaPath: "chats/g/media/cara/gone.jpg", createdAt: 2},
      sys: {senderId: "system", type: "memberAdded", text: "x"},
    } as Record<string, Record<string, unknown>>)[messageId],
    getUser: async (uid) => ({
      me: {displayName: "Me", phoneNumber: "+15550000000"},
      bob: {displayName: "Bob", phoneNumber: "+15550000001", fcmTokens: {a: "secret"}},
    } as Record<string, Record<string, unknown>>)[uid],
    saveReport: async (report) => {
      saved.push(report);
      return "r1";
    },
  };
  return {saved, deps};
}

describe("reportUser handler", () => {
  it("saves a message report with the message as the server has it", async () => {
    const {saved, deps} = reportStore();
    const data = {chatId: "g", uid: "bob", messageId: "m1", reason: "harassment", note: " Please look ", text: "made up"};
    assert.deepEqual(await handleReportUser({auth: me, data}, deps), {reportId: "r1"});
    assert.deepEqual(saved, [{
      status: "open",
      reason: "harassment",
      note: "Please look",
      reporter: {uid: "me", displayName: "Me", phoneNumber: "+15550000000"},
      reported: {uid: "bob", displayName: "Bob", phoneNumber: "+15550000001"},
      chat: {id: "g", isGroup: true, title: "Family", memberIds: ["me", "bob"]},
      message: {id: "m1", senderId: "bob", type: "text", text: "Rude", createdAt: 1},
    }]);
  });

  it("saves a person report, and a report about someone who left the group", async () => {
    const {saved, deps} = reportStore();
    await handleReportUser({auth: me, data: {chatId: "g", uid: "bob", reason: "spam"}}, deps);
    assert.equal(saved[0].message, null);
    assert.equal(saved[0].note, "");
    await handleReportUser({auth: me, data: {chatId: "g", uid: "cara", messageId: "gone", reason: "sexual"}}, deps);
    assert.deepEqual(saved[1].reported, {uid: "cara", displayName: null, phoneNumber: null});
    assert.deepEqual(reportMediaPaths(saved[1]), ["chats/g/media/cara/gone.jpg"]);
  });

  it("rejects bad requests without saving", async () => {
    const {saved, deps} = reportStore();
    const good = {chatId: "g", uid: "bob", messageId: "m1", reason: "spam"};
    await rejectsWithCode(handleReportUser({data: good}, deps), "unauthenticated");
    for (const change of [
      {chatId: "a/b"}, {uid: ""}, {uid: "me"}, {messageId: 5}, {reason: "nope"}, {reason: "toString"},
      {note: "x".repeat(MAX_REPORT_NOTE_LENGTH + 1)},
    ]) {
      await rejectsWithCode(handleReportUser({auth: me, data: {...good, ...change}}, deps), "invalid-argument");
    }
    for (const chatId of ["other", "missing"]) {
      await rejectsWithCode(handleReportUser({auth: me, data: {...good, chatId}}, deps), "permission-denied");
    }
    // Wrong sender, a system line, a missing message, and a person who isn't in the chat.
    for (const change of [{uid: "cara"}, {uid: "system", messageId: "sys"}, {messageId: "nope"}, {uid: "cara", messageId: null}]) {
      await rejectsWithCode(handleReportUser({auth: me, data: {...good, ...change}}, deps), "not-found");
    }
    const limited = reportStore(false);
    await rejectsWithCode(handleReportUser({auth: me, data: good}, limited.deps), "resource-exhausted");
    assert.deepEqual([...saved, ...limited.saved], []);
  });
});

describe("report follow-up", () => {
  const report: ReportDocument = {
    status: "open",
    reason: "violence",
    note: "private note",
    reporter: {uid: "me", displayName: "Me", phoneNumber: null},
    reported: {uid: "bob", displayName: "Bob", phoneNumber: null},
    chat: {id: "g", isGroup: true, title: null, memberIds: ["me", "bob"]},
    message: {
      text: "private words",
      mediaPath: "chats/g/media/bob/a.jpg",
      thumbnailPath: "chats/g/media/cara/b.jpg",
    },
  };

  it("copies only media from the reported person's folder in that chat", () => {
    assert.deepEqual(reportMediaPaths(report), ["chats/g/media/bob/a.jpg"]);
    assert.deepEqual(reportMediaPaths({...report, message: null}), []);
  });

  it("names the people and reason in the push, not the message or note", () => {
    assert.deepEqual(reportNotification(report), {
      title: "New Yak Yak report",
      body: "Me reported a message from Bob: Violence or threats",
    });
    assert.equal(reportNotification({...report, message: null}).body, "Me reported Bob: Violence or threats");
  });

  it("reads who to notify, ignoring anything malformed", () => {
    assert.deepEqual(reportNotifyUids({notifyUids: ["k", "k", 5, "a/b", ""]}), ["k"]);
    assert.deepEqual(reportNotifyUids(undefined), []);
  });
});
