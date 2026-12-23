import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {MAX_GROUP_MEMBERS} from "../src/groupInvites";
import {
  handleAnswerJoinRequest,
  handleOpenJoinLink,
  handleRequestToJoin,
  handleSetJoinLink,
  joinRequestCopy,
  MAX_OPEN_REQUESTS,
  type JoinLinkDeps,
} from "../src/joinLinks";

type Data = Record<string, unknown>;

async function rejectsWithCode(promise: Promise<unknown>, code: string): Promise<void> {
  await assert.rejects(promise, (error: unknown) => {
    assert.ok(error instanceof HttpsError, `expected HttpsError, got ${String(error)}`);
    assert.equal(error.code, code);
    return true;
  });
}

const CODE = "a".repeat(22);
const OTHER_CODE = "b".repeat(22);
const as = (uid: string, data?: unknown) => ({auth: {uid}, data});
const members = (count: number) => ["me", ...Array.from({length: count - 1}, (_, i) => `m${i}`)];

/** One group "c". Like Firestore, a transaction that throws writes nothing, and reads after writes fail. */
function fakeStore(options: {
  memberIds?: string[]; isGroup?: boolean; code?: string; requests?: string[]; invited?: string[]; quota?: boolean;
} = {}) {
  const chat: Data = {
    isGroup: options.isGroup ?? true, memberIds: options.memberIds ?? ["me", "b"], title: "Fam",
    memberPhones: {me: "+15559998888"},
  };
  const state = {
    chat,
    code: options.code,
    requests: new Set(options.requests),
    invited: new Set(options.invited),
    adders: [] as string[][],
    notified: [] as string[],
  };
  const deps: JoinLinkDeps & Parameters<typeof handleRequestToJoin>[1] = {
    consumeInviteQuota: async () => options.quota ?? true,
    notifyMembers: async (_chatId, _chat, uid) => { state.notified.push(uid); },
    runTransaction: async (fn) => {
      const writes: Array<() => void> = [];
      const read = <T>(value: T): T => {
        assert.equal(writes.length, 0, "read after write");
        return value;
      };
      const result = await fn({
        getChat: async (chatId) => read(chatId === "c" ? chat : undefined),
        getUser: async (uid) => read(uid === "ghost" ? undefined : {displayName: uid, phoneNumber: "+15559998888"}),
        getInvite: async (_chatId, uid) => read(state.invited.has(uid) ? {uid} : undefined),
        listInvitedUids: async () => read([...state.invited]),
        getJoinCode: async () => read(state.code),
        getJoinCodeChatId: async (code) => read(code === state.code ? "c" : undefined),
        listJoinRequestUids: async () => read([...state.requests]),
        createJoinLink: (_chatId, code) => { writes.push(() => { state.code = code; }); },
        deleteJoinLink: (_chatId, code) => {
          assert.equal(code, state.code);
          writes.push(() => { state.code = undefined; });
        },
        createJoinRequest: (_chatId, uid) => { writes.push(() => state.requests.add(uid)); },
        deleteJoinRequest: (_chatId, uid) => { writes.push(() => state.requests.delete(uid)); },
        deleteInvite: (_chatId, uid) => { writes.push(() => state.invited.delete(uid)); },
        updateMembers: (_chatId, memberIds) => { writes.push(() => { chat.memberIds = memberIds; }); },
        recordAdder: (...adder) => { writes.push(() => state.adders.push(adder)); },
      });
      writes.forEach((write) => write());
      return result;
    },
  };
  return {state, deps};
}

describe("setJoinLink", () => {
  const set = (store: ReturnType<typeof fakeStore>, enabled: unknown, uid = "me", chatId = "c") =>
    handleSetJoinLink(as(uid, {chatId, enabled}), store.deps);

  it("keeps one code while on, and makes a different one after turning it off", async () => {
    const store = fakeStore();
    const first = (await set(store, true)).code;
    assert.match(first ?? "", /^[A-Za-z0-9_-]{22}$/);
    assert.deepEqual(await set(store, true, "b"), {code: first});
    assert.deepEqual(await set(store, false, "b"), {code: null});
    assert.deepEqual(await set(store, false), {code: null});
    await rejectsWithCode(handleOpenJoinLink(as("new", {code: first}), store.deps), "not-found");
    assert.notEqual((await set(store, true)).code, first);
  });

  it("is for members of groups only", async () => {
    await rejectsWithCode(set(fakeStore(), true, "outsider"), "permission-denied");
    await rejectsWithCode(set(fakeStore(), true, "me", "missing"), "permission-denied");
    await rejectsWithCode(set(fakeStore({isGroup: false}), true), "failed-precondition");
    await rejectsWithCode(set(fakeStore(), "yes"), "invalid-argument");
    await rejectsWithCode(set(fakeStore({quota: false}), true), "resource-exhausted");
    await rejectsWithCode(handleSetJoinLink({data: {chatId: "c", enabled: true}}, fakeStore().deps), "unauthenticated");
  });
});

describe("openJoinLink and requestToJoin", () => {
  it("shows only the group's name, then asks once without adding anyone", async () => {
    const {state, deps} = fakeStore({code: CODE});
    const open = (uid: string) => handleOpenJoinLink(as(uid, {code: CODE}), deps);
    const ask = (uid: string) => handleRequestToJoin(as(uid, {code: CODE}), deps);
    assert.deepEqual(await open("new"), {status: "open", title: "Fam"});
    assert.deepEqual(await ask("new"), {status: "requested", title: "Fam"});
    assert.deepEqual(await ask("new"), {status: "requested", title: "Fam"});
    assert.deepEqual(await open("new"), {status: "requested", title: "Fam"});
    assert.deepEqual(state.notified, ["new"]);
    assert.deepEqual([...state.requests], ["new"]);
    assert.deepEqual(state.chat.memberIds, ["me", "b"]);
  });

  it("sends members to the chat and invited people to their invite", async () => {
    const {state, deps} = fakeStore({code: CODE, invited: ["new"]});
    assert.deepEqual(await handleRequestToJoin(as("b", {code: CODE}), deps), {status: "member", chatId: "c", title: "Fam"});
    assert.deepEqual(await handleRequestToJoin(as("new", {code: CODE}), deps), {status: "invited", title: "Fam"});
    assert.equal(state.requests.size, 0);
    assert.deepEqual(state.notified, []);
  });

  it("refuses links that are wrong, off or to an empty group", async () => {
    for (const handler of [handleOpenJoinLink, handleRequestToJoin]) {
      for (const code of [OTHER_CODE, "short", "a/b", 5, undefined]) {
        await rejectsWithCode(handler(as("new", {code}), fakeStore({code: CODE}).deps), "not-found");
      }
      await rejectsWithCode(handler(as("new", {code: CODE}), fakeStore({code: CODE, memberIds: []}).deps), "not-found");
      await rejectsWithCode(handler({data: {code: CODE}}, fakeStore({code: CODE}).deps), "unauthenticated");
      await rejectsWithCode(handler(as("new", {code: CODE}), fakeStore({code: CODE, quota: false}).deps), "resource-exhausted");
    }
  });

  it("needs a profile, and limits how many can wait", async () => {
    await rejectsWithCode(handleRequestToJoin(as("ghost", {code: CODE}), fakeStore({code: CODE}).deps), "failed-precondition");
    const {state, deps} = fakeStore({code: CODE, requests: Array.from({length: MAX_OPEN_REQUESTS}, (_, i) => `r${i}`)});
    await rejectsWithCode(handleRequestToJoin(as("new", {code: CODE}), deps), "failed-precondition");
    assert.equal(state.requests.size, MAX_OPEN_REQUESTS);
    assert.deepEqual(state.notified, []);
  });
});

describe("answerJoinRequest", () => {
  const answer = (store: ReturnType<typeof fakeStore>, uid: string, accept: unknown, caller = "b") =>
    handleAnswerJoinRequest(as(caller, {chatId: "c", uid, accept}), store.deps);

  it("adds the person, credited to whoever approved, also after the link is off", async () => {
    const store = fakeStore({requests: ["new", "other"], invited: ["new"]});
    assert.deepEqual(await answer(store, "new", true), {joined: true});
    assert.deepEqual(store.state.chat.memberIds, ["me", "b", "new"]);
    assert.deepEqual(store.state.adders, [["c", "new", "b"]]);
    assert.deepEqual([...store.state.requests], ["other"]);
    assert.equal(store.state.invited.size, 0);
    // Someone else approving at the same moment.
    assert.deepEqual(await answer(store, "new", true, "me"), {joined: true});
    assert.equal(store.state.adders.length, 1);
  });

  it("only drops the request when declined", async () => {
    const store = fakeStore({requests: ["new"]});
    assert.deepEqual(await answer(store, "new", false), {joined: false});
    assert.deepEqual(store.state.chat.memberIds, ["me", "b"]);
    assert.equal(store.state.requests.size, 0);
    await rejectsWithCode(answer(store, "new", true), "not-found");
  });

  it("lets nobody approve themselves, or be added without asking", async () => {
    const store = fakeStore({requests: ["new"]});
    await rejectsWithCode(answer(store, "new", true, "new"), "permission-denied");
    await rejectsWithCode(answer(store, "stranger", true), "not-found");
    await rejectsWithCode(answer(store, "new", "yes"), "invalid-argument");
    await rejectsWithCode(answer(store, "a/b", true), "invalid-argument");
    assert.deepEqual(store.state.chat.memberIds, ["me", "b"]);
  });

  it("clears the request of a deleted account", async () => {
    const store = fakeStore({requests: ["ghost"]});
    await rejectsWithCode(answer(store, "ghost", true), "not-found");
    assert.equal(store.state.requests.size, 0);
  });

  it("counts open invites toward the size limit, except the person's own", async () => {
    const full = fakeStore({memberIds: members(MAX_GROUP_MEMBERS - 1), requests: ["new"], invited: ["other"]});
    await rejectsWithCode(answer(full, "new", true, "me"), "failed-precondition");
    assert.equal(full.state.requests.size, 1);
    const own = fakeStore({memberIds: members(MAX_GROUP_MEMBERS - 1), requests: ["new"], invited: ["new"]});
    assert.deepEqual(await answer(own, "new", true, "me"), {joined: true});
  });
});

it("words the notification", () => {
  assert.deepEqual(joinRequestCopy(" Fam ", "Pat"), {title: "Fam", body: "Pat asked to join. Open Info to answer."});
  assert.equal(joinRequestCopy(undefined, "Pat").title, "Group chat");
});
