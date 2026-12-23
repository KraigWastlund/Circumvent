import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {
  handleAddGroupMemberByUid,
  handleCreateGroup,
  handleInviteToGroup,
  handleRespondToGroupInvite,
  MAX_GROUP_MEMBERS,
  type GroupDeps,
  type GroupInvite,
} from "../src/groupInvites";

type Data = Record<string, unknown>;

async function rejectsWithCode(promise: Promise<unknown>, code: string): Promise<void> {
  await assert.rejects(promise, (error: unknown) => {
    assert.ok(error instanceof HttpsError, `expected HttpsError, got ${String(error)}`);
    assert.equal(error.code, code);
    return true;
  });
}

/** In-memory store. Like Firestore, a transaction that throws writes nothing, and reads after writes fail. */
function fakeStore(options: {chats?: Record<string, Data>; users?: string[]; invites?: GroupInvite[]; quota?: boolean; requests?: string[]; blockedBy?: Record<string, Data>}) {
  const chats: Record<string, Data> = {...options.chats};
  const invites = new Map<string, GroupInvite>((options.invites ?? []).map((i) => [`${i.chatId}/${i.uid}`, i]));
  const requests = new Set(options.requests ?? []);
  const adders: Array<{chatId: string; addedUid: string; actorId: string}> = [];
  const users = new Set(options.users ?? ["me", "b", "newbie", "other"]);
  const deps: GroupDeps = {
    consumeInviteQuota: async () => options.quota ?? true,
    runTransaction: async (fn) => {
      const writes: Array<() => void> = [];
      const read = <T>(value: T): T => {
        assert.equal(writes.length, 0, "read after write");
        return value;
      };
      const result = await fn({
        getChat: async (chatId) => read(chats[chatId]),
        getUser: async (uid) => read(users.has(uid)
          ? {displayName: ` ${uid} name `, phoneNumber: "+15559998888"}
          : undefined),
        getBlockedBy: async (uid) => read(options.blockedBy?.[uid]),
        getInvite: async (chatId, uid) => read(invites.get(`${chatId}/${uid}`) as Data | undefined),
        listInvitedUids: async (chatId) => read(
          [...invites.values()].filter((i) => i.chatId === chatId).map((i) => i.uid),
        ),
        createGroup: (creatorUid, title) => {
          writes.push(() => { chats.new = {isGroup: true, memberIds: [creatorUid], title}; });
          return "new";
        },
        createInvite: (i) => writes.push(() => invites.set(`${i.chatId}/${i.uid}`, i)),
        deleteInvite: (chatId, uid) => writes.push(() => invites.delete(`${chatId}/${uid}`)),
        deleteJoinRequest: (chatId, uid) => writes.push(() => requests.delete(`${chatId}/${uid}`)),
        updateMembers: (chatId, memberIds) => writes.push(() => { chats[chatId] = {...chats[chatId], memberIds}; }),
        recordAdder: (chatId, addedUid, actorId) => writes.push(() => adders.push({chatId, addedUid, actorId})),
      });
      writes.forEach((write) => write());
      return result;
    },
  };
  return {chats, invites, requests, adders, deps};
}

const group = (memberIds: string[], extra: Data = {}): Data => ({isGroup: true, memberIds, title: "Fam", ...extra});
const as = (uid: string, data?: unknown) => ({auth: {uid}, data});
const openInvite: GroupInvite = {chatId: "c", uid: "newbie", invitedBy: "me", title: "Fam"};

describe("inviting someone who blocked the caller", () => {
  const refused = async (promise: Promise<unknown>) => {
    await assert.rejects(promise, (error: unknown) => {
      assert.ok(error instanceof HttpsError);
      assert.equal(error.code, "failed-precondition");
      assert.doesNotMatch(error.message, /block/i);
      return true;
    });
  };

  it("is refused in every way of inviting, without saying why", async () => {
    const store = fakeStore({chats: {c: group(["me", "b"])}, blockedBy: {me: {uids: ["x", "newbie"]}}});
    await refused(handleCreateGroup(as("me", {title: "Fam", uids: ["newbie", "other"]}), store.deps));
    await refused(handleInviteToGroup(as("me", {chatId: "c", uids: ["newbie"]}), store.deps));
    await refused(handleAddGroupMemberByUid(as("me", {chatId: "c", uid: "newbie"}), store.deps));
    assert.equal(store.invites.size, 0);
    assert.equal(store.chats.new, undefined);
  });

  it("ignores blocks by or of other people", async () => {
    const store = fakeStore({
      chats: {c: group(["me", "b"])},
      blockedBy: {me: {uids: ["b"]}, b: {uids: ["newbie"]}, newbie: {uids: ["me"]}},
    });
    await handleInviteToGroup(as("me", {chatId: "c", uids: ["newbie"]}), store.deps);
    assert.equal(store.invites.size, 1);
  });
});

describe("createGroup", () => {
  it("puts only the creator in the group and invites everyone else", async () => {
    const store = fakeStore({});
    const response = await handleCreateGroup(as("me", {title: " Fam ", uids: ["b", "newbie", "b", "me"]}), store.deps);
    assert.deepEqual(response, {chatId: "new", invited: ["b", "newbie"]});
    assert.deepEqual(store.chats.new, {isGroup: true, memberIds: ["me"], title: "Fam"});
    assert.deepEqual([...store.invites.values()], ["b", "newbie"].map((uid) => (
      {chatId: "new", uid, invitedBy: "me", inviterName: "me name", title: "Fam"}
    )));
    assert.ok(!JSON.stringify([response, store.chats, [...store.invites.values()]]).includes("555"));
  });

  it("skips people without an account, and fails without a trace when none have one", async () => {
    const store = fakeStore({});
    assert.deepEqual(
      (await handleCreateGroup(as("me", {title: "Fam", uids: ["ghost", "b"]}), store.deps)).invited,
      ["b"],
    );
    const empty = fakeStore({});
    await rejectsWithCode(handleCreateGroup(as("me", {title: "Fam", uids: ["ghost"]}), empty.deps), "not-found");
    assert.deepEqual(empty.chats, {});
  });

  it("rejects bad requests, signed-out callers and too many calls", async () => {
    const {deps, chats} = fakeStore({});
    await rejectsWithCode(handleCreateGroup({data: {title: "Fam", uids: ["b"]}}, deps), "unauthenticated");
    for (const data of [
      undefined, {}, {title: "Fam"}, {title: "Fam", uids: []}, {title: "Fam", uids: ["me"]},
      {title: "Fam", uids: ["a/b"]}, {title: "Fam", uids: [5]}, {title: " ", uids: ["b"]},
      {title: "x".repeat(81), uids: ["b"]}, {uids: ["b"]},
    ]) {
      await rejectsWithCode(handleCreateGroup(as("me", data), deps), "invalid-argument");
    }
    const tooMany = Array.from({length: MAX_GROUP_MEMBERS}, (_, i) => `u${i}`);
    await rejectsWithCode(handleCreateGroup(as("me", {title: "Fam", uids: tooMany}), deps), "failed-precondition");
    await rejectsWithCode(
      handleCreateGroup(as("me", {title: "Fam", uids: ["b"]}), fakeStore({quota: false}).deps),
      "resource-exhausted",
    );
    assert.deepEqual(chats, {});
  });
});

describe("inviteToGroup", () => {
  it("creates an invite and leaves the members alone", async () => {
    const store = fakeStore({chats: {c: group(["me", "b"])}});
    assert.deepEqual(
      await handleInviteToGroup(as("me", {chatId: "c", uids: ["newbie", "b"]}), store.deps),
      {invited: ["newbie"]},
    );
    assert.deepEqual(store.chats.c.memberIds, ["me", "b"]);
    assert.deepEqual([...store.invites.keys()], ["c/newbie"]);
    assert.deepEqual(store.adders, []);
  });

  it("keeps an invite that is already open", async () => {
    const store = fakeStore({chats: {c: group(["me", "b"])}, invites: [openInvite]});
    assert.deepEqual(
      await handleInviteToGroup(as("b", {chatId: "c", uids: ["newbie"]}), store.deps),
      {invited: ["newbie"]},
    );
    assert.equal(store.invites.get("c/newbie")?.invitedBy, "me");
  });

  it("rejects outsiders and missing chats alike, 1:1 chats, members and unknown people", async () => {
    const {deps, invites} = fakeStore({chats: {
      c: group(["me", "b"]), theirs: group(["b"]), dm: group(["me", "b"], {isGroup: false}),
    }});
    const call = (chatId: string, uid: string) => handleInviteToGroup(as("me", {chatId, uids: [uid]}), deps);
    await rejectsWithCode(call("theirs", "newbie"), "permission-denied");
    await rejectsWithCode(call("missing", "newbie"), "permission-denied");
    await rejectsWithCode(call("dm", "newbie"), "failed-precondition");
    await rejectsWithCode(call("c", "b"), "already-exists");
    await rejectsWithCode(call("c", "ghost"), "not-found");
    assert.equal(invites.size, 0);
  });

  it("counts open invites toward the size limit", async () => {
    const members = ["me", ...Array.from({length: MAX_GROUP_MEMBERS - 2}, (_, i) => `m${i}`)];
    const store = fakeStore({chats: {c: group(members)}});
    await handleInviteToGroup(as("me", {chatId: "c", uids: ["newbie"]}), store.deps);
    await rejectsWithCode(
      handleInviteToGroup(as("me", {chatId: "c", uids: ["other"]}), store.deps),
      "failed-precondition",
    );
    assert.deepEqual([...store.invites.keys()], ["c/newbie"]);
  });
});

describe("addGroupMemberByUid (older builds)", () => {
  it("invites instead of adding", async () => {
    const store = fakeStore({chats: {c: group(["me", "b"])}});
    assert.deepEqual(
      await handleAddGroupMemberByUid(as("me", {chatId: "c", uid: "newbie"}), store.deps),
      {added: false, invited: true, uid: "newbie"},
    );
    assert.deepEqual(store.chats.c.memberIds, ["me", "b"]);
    assert.ok(store.invites.has("c/newbie"));
  });

  it("validates the request shape", async () => {
    const {deps} = fakeStore({chats: {c: group(["me", "b"])}});
    for (const data of [undefined, {}, {chatId: "c"}, {uid: "newbie"}, {chatId: "a/b", uid: "x"}, {chatId: "c", uid: 5}]) {
      await rejectsWithCode(handleAddGroupMemberByUid(as("me", data), deps), "invalid-argument");
    }
  });
});

describe("respondToGroupInvite", () => {
  const seeded = (memberIds = ["me", "b"]) => fakeStore({chats: {c: group(memberIds)}, invites: [openInvite]});

  it("adds the person when they accept, credited to whoever invited them", async () => {
    const store = seeded();
    assert.deepEqual(await handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: true}), store.deps), {joined: true});
    assert.deepEqual(store.chats.c, group(["me", "b", "newbie"]));
    assert.deepEqual(store.adders, [{chatId: "c", addedUid: "newbie", actorId: "me"}]);
    assert.equal(store.invites.size, 0);
    // A second tap changes nothing.
    assert.deepEqual(await handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: true}), store.deps), {joined: true});
    assert.equal(store.adders.length, 1);
  });

  it("also drops the request to join of someone who had asked", async () => {
    const store = fakeStore({
      chats: {c: group(["me"])}, invites: [openInvite], requests: ["c/newbie", "c/other"],
    });
    await handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: true}), store.deps);
    assert.deepEqual([...store.requests], ["c/other"]);
  });

  it("only removes the invite when they decline", async () => {
    const store = seeded();
    assert.deepEqual(await handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: false}), store.deps), {joined: false});
    assert.deepEqual(store.chats.c.memberIds, ["me", "b"]);
    assert.equal(store.invites.size, 0);
    await rejectsWithCode(handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: true}), store.deps), "not-found");
  });

  it("lets nobody join on someone else's invite, or without saying yes", async () => {
    const store = seeded();
    await rejectsWithCode(handleRespondToGroupInvite(as("other", {chatId: "c", accept: true}), store.deps), "not-found");
    await rejectsWithCode(handleRespondToGroupInvite({data: {chatId: "c", accept: true}}, store.deps), "unauthenticated");
    await rejectsWithCode(handleRespondToGroupInvite(as("newbie", {chatId: "c"}), store.deps), "invalid-argument");
    await rejectsWithCode(handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: "yes"}), store.deps), "invalid-argument");
    assert.deepEqual(store.chats.c.memberIds, ["me", "b"]);
    assert.equal(store.invites.size, 1);
  });

  it("clears an invite to a group everyone left, and keeps one to a full group", async () => {
    const empty = seeded([]);
    await rejectsWithCode(handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: true}), empty.deps), "not-found");
    assert.equal(empty.invites.size, 0);

    const full = seeded(Array.from({length: MAX_GROUP_MEMBERS}, (_, i) => `m${i}`));
    await rejectsWithCode(handleRespondToGroupInvite(as("newbie", {chatId: "c", accept: true}), full.deps), "failed-precondition");
    assert.equal(full.invites.size, 1);
  });
});
