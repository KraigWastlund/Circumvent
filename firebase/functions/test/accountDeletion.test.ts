import assert from "node:assert/strict";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {deleteSignIn, handleDeleteMyAccount, type DeletionStep} from "../src/accountDeletion";

function recorder(failAt?: DeletionStep) {
  const ran: string[] = [];
  const failed: string[] = [];
  const step = (name: DeletionStep) => async (uid: string) => {
    ran.push(`${name}:${uid}`);
    if (name === failAt) {
      throw new Error("boom");
    }
  };
  return {
    ran,
    failed,
    deps: {
      deleteIdentity: step("identity"),
      deleteOwnFiles: step("files"),
      leaveChats: step("chats"),
      leaveGames: step("games"),
      deleteSignIn: step("signIn"),
      onStepFailed: (_uid: string, name: DeletionStep) => {
        failed.push(name);
      },
    },
  };
}

const ALL_STEPS = ["identity:me", "files:me", "chats:me", "games:me", "signIn:me"];

describe("deleteMyAccount handler", () => {
  it("rejects signed-out callers without deleting anything", async () => {
    const {ran, deps} = recorder();
    await assert.rejects(handleDeleteMyAccount({auth: null}, deps), (error: unknown) => (
      error instanceof HttpsError && error.code === "unauthenticated"
    ));
    assert.deepEqual(ran, []);
  });

  it("deletes the caller, whoever the request names, and the sign-in account last", async () => {
    const {ran, deps} = recorder();
    const response = await handleDeleteMyAccount({auth: {uid: "me"}, data: {uid: "victim"}}, deps);
    assert.deepEqual(response, {deleted: true});
    assert.deepEqual(ran, ALL_STEPS);
  });

  it("stops at a failed step, keeping the sign-in account, and reports it", async () => {
    for (const [index, step] of (["identity", "files", "chats", "games", "signIn"] as const).entries()) {
      const {ran, failed, deps} = recorder(step);
      await assert.rejects(handleDeleteMyAccount({auth: {uid: "me"}}, deps), (error: unknown) => (
        error instanceof HttpsError && error.code === "internal" && !error.message.includes("boom")
      ));
      assert.deepEqual(ran, ALL_STEPS.slice(0, index + 1));
      assert.deepEqual(failed, [step]);
    }
  });
});

describe("deleteSignIn", () => {
  it("counts an already deleted account as done, and nothing else", async () => {
    const failing = (code: string) => ({
      deleteUser: async () => {
        throw Object.assign(new Error(code), {code});
      },
    });
    await deleteSignIn(failing("auth/user-not-found"), "me");
    await assert.rejects(deleteSignIn(failing("auth/internal-error"), "me"));
  });
});
