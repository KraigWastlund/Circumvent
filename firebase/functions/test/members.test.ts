import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {
  MAX_GROUP_MEMBERS,
  SEARCH_MAX_RESULTS,
  SEARCH_RATE_LIMIT,
  SEARCH_RATE_WINDOW_MS,
  applyRateLimit,
  foldForSearch,
  handleAddGroupMemberByUid,
  handleSearchUsersByName,
  nameMatches,
  parseAddMemberRequest,
  parseSearchQuery,
  planAddMember,
  searchProfiles,
  type AddMemberPlan,
  type ProfileRecord,
} from "../src/members";

function profile(
  id: string,
  displayName: string,
  extra: Record<string, unknown> = {},
): ProfileRecord {
  return {id, data: {uid: id, displayName, avatarColor: "#336699", ...extra}};
}

async function rejectsWithCode(promise: Promise<unknown>, code: string): Promise<void> {
  await assert.rejects(promise, (error: unknown) => {
    assert.ok(error instanceof HttpsError, `expected HttpsError, got ${String(error)}`);
    assert.equal(error.code, code);
    return true;
  });
}

function throwsWithCode(fn: () => unknown, code: string): void {
  assert.throws(fn, (error: unknown) => {
    assert.ok(error instanceof HttpsError, `expected HttpsError, got ${String(error)}`);
    assert.equal(error.code, code);
    return true;
  });
}

function searchDeps(profiles: ProfileRecord[], allowed = true) {
  const calls: string[] = [];
  return {
    calls,
    deps: {
      consumeSearchQuota: async (uid: string) => {
        calls.push(uid);
        return allowed;
      },
      listProfiles: async () => profiles,
    },
  };
}

describe("searchUsersByName handler", () => {
  it("rejects unauthenticated callers before touching quota or profiles", async () => {
    const {calls, deps} = searchDeps([profile("a", "Alice")]);
    await rejectsWithCode(handleSearchUsersByName({data: {query: "al"}}, deps), "unauthenticated");
    await rejectsWithCode(
      handleSearchUsersByName({auth: null, data: {query: "al"}}, deps),
      "unauthenticated",
    );
    await rejectsWithCode(
      handleSearchUsersByName({auth: {uid: ""}, data: {query: "al"}}, deps),
      "unauthenticated",
    );
    assert.deepEqual(calls, []);
  });

  it("rejects queries shorter than 2 characters after trimming", async () => {
    const {calls, deps} = searchDeps([profile("a", "Alice")]);
    for (const query of ["", "a", "  a  ", "   "]) {
      await rejectsWithCode(
        handleSearchUsersByName({auth: {uid: "me"}, data: {query}}, deps),
        "invalid-argument",
      );
    }
    await rejectsWithCode(
      handleSearchUsersByName({auth: {uid: "me"}, data: {query: 42}}, deps),
      "invalid-argument",
    );
    await rejectsWithCode(
      handleSearchUsersByName({auth: {uid: "me"}, data: undefined}, deps),
      "invalid-argument",
    );
    assert.deepEqual(calls, []);
  });

  it("rejects overlong queries", async () => {
    const {deps} = searchDeps([]);
    await rejectsWithCode(
      handleSearchUsersByName({auth: {uid: "me"}, data: {query: "x".repeat(41)}}, deps),
      "invalid-argument",
    );
  });

  it("returns resource-exhausted when the quota is used up", async () => {
    const {calls, deps} = searchDeps([profile("a", "Alice")], false);
    await rejectsWithCode(
      handleSearchUsersByName({auth: {uid: "me"}, data: {query: "al"}}, deps),
      "resource-exhausted",
    );
    assert.deepEqual(calls, ["me"]);
  });

  it("charges the caller's quota and returns matches", async () => {
    const {calls, deps} = searchDeps([profile("a", "Alice"), profile("b", "Bob")]);
    const response = await handleSearchUsersByName(
      {auth: {uid: "me"}, data: {query: " AL "}},
      deps,
    );
    assert.deepEqual(calls, ["me"]);
    assert.deepEqual(response, {results: [{uid: "a", displayName: "Alice", avatarColor: "#336699"}]});
  });
});

describe("searchProfiles", () => {
  const people = [
    profile("u1", "alice Smith"),
    profile("u2", "ALBERT"),
    profile("u3", "Bob Alder"),
    profile("u4", "Carol"),
    profile("u5", "José Álvarez"),
  ];

  it("matches the whole-name prefix case-insensitively", () => {
    assert.deepEqual(
      searchProfiles(people, "AL", "me").map((r) => r.uid),
      // Albert, Alice, Bob Alder (word prefix), José Álvarez (word prefix, accent folded)
      ["u2", "u1", "u3", "u5"],
    );
    assert.deepEqual(searchProfiles(people, "carol", "me").map((r) => r.uid), ["u4"]);
  });

  it("also matches the prefix of any word in the name", () => {
    assert.deepEqual(searchProfiles(people, "smi", "me").map((r) => r.uid), ["u1"]);
  });

  it("does not match in the middle of a word", () => {
    assert.deepEqual(searchProfiles(people, "ice", "me"), []);
    assert.deepEqual(searchProfiles(people, "mith", "me"), []);
  });

  it("folds accents and repeated whitespace", () => {
    assert.equal(foldForSearch("  José   ÁLVAREZ "), "jose alvarez");
    assert.deepEqual(searchProfiles(people, "jose", "me").map((r) => r.uid), ["u5"]);
    assert.ok(nameMatches("Mary  Ann", "mary ann"));
  });

  it("excludes the caller", () => {
    assert.deepEqual(searchProfiles(people, "al", "u1").map((r) => r.uid), ["u2", "u3", "u5"]);
  });

  it("caps results at 10 and sorts deterministically by lowercased name, then uid", () => {
    const many: ProfileRecord[] = [];
    for (let index = 0; index < 25; index += 1) {
      const suffix = String(24 - index).padStart(2, "0");
      many.push(profile(`id${suffix}`, `Sam ${suffix}`));
    }
    many.push(profile("zz", "sam 00"));
    const results = searchProfiles(many, "sam", "me");
    assert.equal(results.length, SEARCH_MAX_RESULTS);
    assert.deepEqual(
      results.map((r) => r.displayName),
      ["Sam 00", "sam 00", "Sam 01", "Sam 02", "Sam 03", "Sam 04", "Sam 05", "Sam 06", "Sam 07", "Sam 08"],
    );
    assert.deepEqual(searchProfiles([...many].reverse(), "sam", "me"), results);
  });

  it("returns only uid, displayName, avatarColor and photoURL — never phone numbers", () => {
    const leaky: ProfileRecord[] = [
      profile("p1", "Pat", {
        phoneNumber: "+15551234567",
        phone: "+15551234567",
        e164: "+15551234567",
        fcmTokens: {d: "token"},
        updatedAt: new Date(),
        photoURL: "https://example.com/p.jpg",
      }),
      profile("p2", "Patty", {photoURL: "http://insecure.example.com/p.jpg"}),
      {id: "p3", data: {displayName: "Paula", avatarColor: "not-a-color", phoneNumber: "+15550000000"}},
    ];
    const results = searchProfiles(leaky, "pa", "me");
    assert.deepEqual(results, [
      {uid: "p1", displayName: "Pat", avatarColor: "#336699", photoURL: "https://example.com/p.jpg"},
      {uid: "p2", displayName: "Patty", avatarColor: "#336699"},
      {uid: "p3", displayName: "Paula", avatarColor: "#8E8E93"},
    ]);
    for (const result of results) {
      for (const key of Object.keys(result)) {
        assert.ok(["uid", "displayName", "avatarColor", "photoURL"].includes(key), key);
      }
    }
    assert.ok(!JSON.stringify(results).includes("555"));
  });

  it("skips profiles without a usable name", () => {
    const records: ProfileRecord[] = [
      {id: "x", data: undefined},
      {id: "y", data: {displayName: "   "}},
      {id: "z", data: {displayName: 7}},
      profile("ok", "Zed"),
    ];
    assert.deepEqual(searchProfiles(records, "ze", "me").map((r) => r.uid), ["ok"]);
  });
});

describe("parseSearchQuery", () => {
  it("trims and accepts 2-40 characters", () => {
    assert.equal(parseSearchQuery({query: "  Al  "}), "Al");
    assert.equal(parseSearchQuery({query: "x".repeat(40)}), "x".repeat(40));
    throwsWithCode(() => parseSearchQuery({query: "x".repeat(41)}), "invalid-argument");
    throwsWithCode(() => parseSearchQuery(["al"]), "invalid-argument");
  });
});

describe("applyRateLimit", () => {
  it(`allows ${SEARCH_RATE_LIMIT} searches per minute, then blocks`, () => {
    let state: unknown = undefined;
    const start = 1_000_000;
    for (let index = 0; index < SEARCH_RATE_LIMIT; index += 1) {
      const decision = applyRateLimit(state, start + index * 100);
      assert.equal(decision.allowed, true, `search ${index + 1}`);
      state = decision.next;
    }
    const blocked = applyRateLimit(state, start + 5_000);
    assert.equal(blocked.allowed, false);
    assert.deepEqual(blocked.next, state);
    assert.equal(applyRateLimit(state, start + SEARCH_RATE_WINDOW_MS - 1).allowed, false);
  });

  it("opens a new window after a minute", () => {
    const full = {windowStartMs: 0, count: SEARCH_RATE_LIMIT};
    const decision = applyRateLimit(full, SEARCH_RATE_WINDOW_MS);
    assert.deepEqual(decision, {allowed: true, next: {windowStartMs: SEARCH_RATE_WINDOW_MS, count: 1}});
  });

  it("treats missing, malformed or future-dated state as a fresh window", () => {
    for (const state of [undefined, null, {}, {windowStartMs: "x", count: 1}, {windowStartMs: 5_000, count: 999}]) {
      assert.deepEqual(applyRateLimit(state, 1_000), {allowed: true, next: {windowStartMs: 1_000, count: 1}});
    }
  });
});

// ---------------------------------------------------------------
// addGroupMemberByUid
// ---------------------------------------------------------------

function groupChat(memberIds: string[], extra: Record<string, unknown> = {}): Record<string, unknown> {
  const memberPhones: Record<string, string> = {};
  memberIds.forEach((id, index) => {
    memberPhones[id] = `+1555000${String(index).padStart(4, "0")}`;
  });
  return {isGroup: true, memberIds, memberPhones, title: "Fam", ...extra};
}

function fakeStore(
  chats: Record<string, Record<string, unknown>>,
  users: Record<string, Record<string, unknown>>,
  blockedBy: Record<string, Record<string, unknown>> = {},
) {
  const writes: Array<{chatId: string; plan: AddMemberPlan}> = [];
  const adders: Array<{chatId: string; addedUid: string; actorId: string}> = [];
  return {
    writes,
    adders,
    deps: {
      runTransaction: async <T>(fn: (tx: {
        getChat(chatId: string): Promise<Record<string, unknown> | undefined>;
        getUser(uid: string): Promise<Record<string, unknown> | undefined>;
        getBlockedBy(uid: string): Promise<Record<string, unknown> | undefined>;
        updateChatMembers(chatId: string, plan: AddMemberPlan): void;
        recordAdder(chatId: string, addedUid: string, actorId: string): void;
      }) => Promise<T>) => fn({
        getChat: async (chatId) => chats[chatId],
        getUser: async (uid) => users[uid],
        getBlockedBy: async (uid) => blockedBy[uid],
        updateChatMembers: (chatId, plan) => {
          writes.push({chatId, plan});
        },
        recordAdder: (chatId, addedUid, actorId) => {
          adders.push({chatId, addedUid, actorId});
        },
      }),
    },
  };
}

describe("addGroupMemberByUid handler", () => {
  const users = {
    newbie: {uid: "newbie", displayName: "Newbie", phoneNumber: "+15559998888"},
    nophone: {uid: "nophone", displayName: "No Phone"},
  };

  it("requires sign-in", async () => {
    const {writes, deps} = fakeStore({c: groupChat(["me", "b"])}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({data: {chatId: "c", uid: "newbie"}}, deps),
      "unauthenticated",
    );
    assert.deepEqual(writes, []);
  });

  it("validates the request shape", async () => {
    const {deps} = fakeStore({c: groupChat(["me", "b"])}, users);
    for (const data of [undefined, {}, {chatId: "c"}, {uid: "newbie"}, {chatId: "a/b", uid: "x"}, {chatId: "c", uid: 5}]) {
      await rejectsWithCode(
        handleAddGroupMemberByUid({auth: {uid: "me"}, data}, deps),
        "invalid-argument",
      );
    }
    throwsWithCode(() => parseAddMemberRequest({chatId: "c", uid: "x".repeat(129)}), "invalid-argument");
  });

  it("writes the target's phone server-side, keeps existing phones, and returns no phone", async () => {
    const chat = groupChat(["me", "b"]);
    const {writes, deps} = fakeStore({c: chat}, users);
    const response = await handleAddGroupMemberByUid(
      {auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}},
      deps,
    );
    assert.deepEqual(response, {added: true, uid: "newbie"});
    assert.ok(!JSON.stringify(response).includes("555"));
    assert.deepEqual(writes, [{
      chatId: "c",
      plan: {
        memberIds: ["me", "b", "newbie"],
        memberPhones: {me: "+15550000000", b: "+15550000001", newbie: "+15559998888"},
      },
    }]);
    const plan = writes[0].plan;
    assert.deepEqual(Object.keys(plan.memberPhones).sort(), [...plan.memberIds].sort());
  });

  it("records who added the person, and nothing when the add is rejected", async () => {
    const {adders, deps} = fakeStore({c: groupChat(["me", "b"])}, users);
    await handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}}, deps);
    assert.deepEqual(adders, [{chatId: "c", addedUid: "newbie", actorId: "me"}]);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "ghost"}}, deps),
      "not-found",
    );
    assert.equal(adders.length, 1);
  });

  it("rejects a caller who is not a member, or a missing chat, with permission-denied", async () => {
    const {writes, deps} = fakeStore({c: groupChat(["a", "b"])}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}}, deps),
      "permission-denied",
    );
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "missing", uid: "newbie"}}, deps),
      "permission-denied",
    );
    assert.deepEqual(writes, []);
  });

  it("rejects 1:1 chats", async () => {
    const {writes, deps} = fakeStore({dm: groupChat(["me", "b"], {isGroup: false})}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "dm", uid: "newbie"}}, deps),
      "failed-precondition",
    );
    assert.deepEqual(writes, []);
  });

  it("rejects someone who is already a member", async () => {
    const {writes, deps} = fakeStore({c: groupChat(["me", "newbie"])}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}}, deps),
      "already-exists",
    );
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "me"}}, deps),
      "already-exists",
    );
    assert.deepEqual(writes, []);
  });

  it(`rejects a full group (${MAX_GROUP_MEMBERS} members)`, async () => {
    const members = ["me", ...Array.from({length: MAX_GROUP_MEMBERS - 1}, (_, i) => `m${i}`)];
    const {writes, deps} = fakeStore({c: groupChat(members)}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}}, deps),
      "failed-precondition",
    );
    assert.deepEqual(writes, []);

    const almost = fakeStore({c: groupChat(members.slice(0, MAX_GROUP_MEMBERS - 1))}, users);
    await handleAddGroupMemberByUid(
      {auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}},
      almost.deps,
    );
    assert.equal(almost.writes[0].plan.memberIds.length, MAX_GROUP_MEMBERS);
  });

  it("rejects a target with no user document", async () => {
    const {writes, deps} = fakeStore({c: groupChat(["me", "b"])}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "ghost"}}, deps),
      "not-found",
    );
    assert.deepEqual(writes, []);
  });

  it("rejects adding someone who blocked the caller, without saying why", async () => {
    const request = {auth: {uid: "me"}, data: {chatId: "c", uid: "newbie"}};
    const {writes, deps} = fakeStore({c: groupChat(["me", "b"])}, users, {me: {uids: ["x", "newbie"]}});
    await assert.rejects(handleAddGroupMemberByUid(request, deps), (error: unknown) => {
      assert.ok(error instanceof HttpsError);
      assert.equal(error.code, "failed-precondition");
      assert.doesNotMatch(error.message, /block/i);
      return true;
    });
    assert.deepEqual(writes, []);

    // Blocks by other people, or of other people, don't matter.
    const other = fakeStore({c: groupChat(["me", "b"])}, users, {me: {uids: ["x"]}, b: {uids: ["newbie"]}});
    await handleAddGroupMemberByUid(request, other.deps);
    assert.equal(other.writes.length, 1);
  });

  it("rejects a target without a valid phone number", async () => {
    const {writes, deps} = fakeStore({c: groupChat(["me", "b"])}, users);
    await rejectsWithCode(
      handleAddGroupMemberByUid({auth: {uid: "me"}, data: {chatId: "c", uid: "nophone"}}, deps),
      "failed-precondition",
    );
    assert.deepEqual(writes, []);
  });
});

describe("planAddMember", () => {
  it("drops stray memberPhones keys so keys always equal memberIds", () => {
    const plan = planAddMember({
      callerUid: "me",
      targetUid: "t",
      chat: {
        isGroup: true,
        memberIds: ["me", "b"],
        memberPhones: {me: "+15550000000", b: "+15550000001", gone: "+15550000002"},
      },
      targetUser: {phoneNumber: "+15559998888"},
    });
    assert.deepEqual(plan, {
      memberIds: ["me", "b", "t"],
      memberPhones: {me: "+15550000000", b: "+15550000001", t: "+15559998888"},
    });
  });
});
