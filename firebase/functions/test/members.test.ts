import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {
  SEARCH_MAX_RESULTS,
  SEARCH_RATE_LIMIT,
  SEARCH_RATE_WINDOW_MS,
  applyRateLimit,
  foldForSearch,
  handleSearchUsersByName,
  nameMatches,
  parseSearchQuery,
  searchProfiles,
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
