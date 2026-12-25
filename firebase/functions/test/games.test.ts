import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {
  canSomeoneStillPlay,
  cardText,
  finishDueGame,
  GAME_LENGTH_MS,
  handleJoinGame,
  handleStartGame,
  handleSubmitGame,
  pickQuestions,
  resultText,
  winnersOf,
  withShuffledChoices,
  type Difficulty,
  type GameEnding,
  type GameTransaction,
  type Question,
  type QuestionLists,
} from "../src/games";

type Data = Record<string, unknown>;

/** Made-up examples the iOS tests decode too. Compiled tests run from lib-test/test. */
const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8"));
const QUESTIONS: Question[] = contract.results.questions;
const RIGHT = QUESTIONS.map((question) => question.answer);
const START = Date.parse("2026-01-01T12:00:00Z");
/** Leaves `shuffled` in order. */
const IN_ORDER = () => 0.999;

/** Made-up IDs that say their difficulty, such as "easy-0". */
const idsOf = (difficulty: Difficulty, count: number) => Array.from({length: count}, (_, index) => `${difficulty}-${index}`);
const difficultiesOf = (ids: string[]) => ids.map((id) => id.split("-")[0]);

const as = (uid: string, data: Data = {}) => ({auth: {uid}, data: {chatId: "chat1", gameId: "game1", ...data}});
const answers = (right: number) => RIGHT.map((answer, index) => (index < right ? answer : (answer + 1) % 4));

/** In-memory store. Like Firestore, a transaction that throws writes nothing, and reads after writes fail. */
function fakeStore(options: {
  members?: string[]; chat?: Data; deleted?: string[]; blocks?: Record<string, string[]>;
  bankSizes?: Partial<Record<Difficulty, number>>;
} = {}) {
  const {easy = 100, medium = 100, hard = 100} = options.bankSizes ?? {};
  const state = {
    now: START,
    chat: {isGroup: true, title: "Family", memberIds: options.members ?? ["ann", "ben", "cat"], ...options.chat} as Data,
    deleted: options.deleted ?? [],
    blocks: options.blocks ?? {},
    bank: {easy: idsOf("easy", easy), medium: idsOf("medium", medium), hard: idsOf("hard", hard)},
    history: {easy: [], medium: [], hard: []} as QuestionLists,
    startCounts: {} as Record<string, Data>,
    /** The questions of each game that started. */
    asked: [] as string[][],
    levels: [] as string[],
    card: undefined as Data | undefined,
    game: undefined as Data | undefined,
    results: undefined as Data | undefined,
    secrets: undefined as Data | undefined,
    announced: [] as GameEnding[],
  };
  const deps = {
    now: () => new Date(state.now),
    random: IN_ORDER,
    announce: async (ending: GameEnding) => { state.announced.push(ending); },
    runTransaction: async <T>(fn: (tx: GameTransaction) => Promise<T>): Promise<T> => {
      const writes: Array<() => void> = [];
      let asking: string[] = [];
      const read = async <V>(value: V): Promise<V> => {
        assert.equal(writes.length, 0, "read after write");
        return structuredClone(value);
      };
      const change = (key: "game" | "results" | "secrets", fields: (old: Data) => Data) => {
        writes.push(() => { state[key] = {...state[key], ...fields(state[key]!)}; });
      };
      const result = await fn({
        getChat: () => read(state.chat),
        deletedAmong: (uids) => read(uids.filter((uid) => state.deleted.includes(uid))),
        getBlocked: (uid) => read(state.blocks[uid] ?? []),
        getCard: () => read(state.card),
        getGame: async () => {
          const game = await read({...state.game, finishBy: undefined} as Data);
          const finishBy = state.game?.finishBy as number | undefined;
          return state.game && {...game, ...(finishBy ? {finishBy: {toMillis: () => finishBy}} : {})};
        },
        getResults: () => read(state.results),
        getSecrets: () => read(state.secrets),
        getQuestionIds: () => read(state.bank),
        getQuestions: (ids) => {
          asking = ids;
          return read(ids.map((_, index) => ({...QUESTIONS[index]})));
        },
        getHistory: () => read(state.history),
        getStartCount: (uid) => read(state.startCounts[uid]),
        createGame: ({level, starterUid, questions, finishBy}) => {
          writes.push(() => {
            state.asked.push(asking);
            state.levels.push(level);
            state.card = {senderId: starterUid};
            state.game = {status: "open", playerIds: [], playedIds: [], finishBy: finishBy.getTime()};
            state.results = {questions, scores: {}};
            state.secrets = {questions, picks: {}};
          });
          return "game1";
        },
        setHistory: (_, lists) => writes.push(() => { state.history = {...state.history, ...lists}; }),
        setStartCount: (uid, count) => writes.push(() => { state.startCounts[uid] = {...count}; }),
        addPlayer: (_chat, _game, uid) => change("game", (game) => ({playerIds: [...game.playerIds as string[], uid]})),
        saveAnswers: (_chat, _game, uid, picks, score) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", (results) => ({scores: {...results.scores as Data, [uid]: score}}));
          change("secrets", (secrets) => ({picks: {...secrets.picks as Data, [uid]: picks}}));
        },
        finishGame: () => change("game", () => ({status: "finished", finishBy: undefined})),
      });
      writes.forEach((write) => write());
      return result;
    },
  };
  const start = (uid = "ann", level = "easy") => handleStartGame(as(uid, {kind: "trivia", level}), deps);
  const join = (uid: string) => handleJoinGame(as(uid), deps);
  const submit = (uid: string, right = 10) => handleSubmitGame(as(uid, {answers: answers(right)}), deps);
  const play = async (uid: string, right = 10) => {
    await join(uid);
    return submit(uid, right);
  };
  return {state, deps, start, join, submit, play};
}

async function started(options: Parameters<typeof fakeStore>[0] = {}) {
  const store = fakeStore(options);
  await store.start((options.members ?? ["ann"])[0]);
  return store;
}

async function refused(promise: Promise<unknown>, reason: string): Promise<void> {
  await assert.rejects(promise, (error: unknown) => {
    assert.ok(error instanceof HttpsError, String(error));
    assert.equal(error.code, "failed-precondition");
    assert.deepEqual(error.details, {reason});
    assert.equal(error.message, contract.refusals[reason]);
    return true;
  });
}

const rejectsWith = (promise: Promise<unknown>, code: string) => assert.rejects(promise, (error: unknown) => (
  error instanceof HttpsError && error.code === code
));

const people = (count: number) => Array.from({length: count}, (_, index) => `p${index}`);

describe("picking questions", () => {
  const bank = (size: number) => Array.from({length: size}, (_, index) => `q${index}`);

  it("asks 100 questions once each over 10 games, then the ones used longest ago", () => {
    let history: string[] = [];
    const games = Array.from({length: 11}, () => {
      const picked = pickQuestions(bank(100), history, 10, Math.random)!;
      history = picked.history;
      return picked.ids;
    });
    assert.equal(new Set(games.slice(0, 10).flat()).size, 100);
    assert.deepEqual(games[10], games[0]);
  });

  it("finishes what is left before repeating", () => {
    let history: string[] = [];
    const games = Array.from({length: 4}, () => {
      const picked = pickQuestions(bank(25), history, 10, Math.random)!;
      history = picked.history;
      return picked.ids;
    });
    assert.equal(new Set(games.slice(0, 3).flatMap((ids, index) => ids.slice(0, index === 2 ? 5 : 10))).size, 25);
    assert.deepEqual(games[2].slice(5), games[0].slice(0, 5));
    // The next round goes on with what it hasn't had yet.
    assert.deepEqual(games[3], [...games[0].slice(5), ...games[1].slice(0, 5)]);
  });

  it("forgets questions that were taken out of the bank, and needs enough of them", () => {
    const picked = pickQuestions(bank(10), ["gone", "q3"], 10, Math.random)!;
    assert.deepEqual([...picked.ids].sort(), bank(10).sort());
    assert.equal(picked.ids[9], "q3");
    assert.ok(!picked.history.includes("gone"));
    assert.equal(pickQuestions(bank(9), [], 10, Math.random), undefined);
    assert.equal(pickQuestions(bank(3), [], 3, Math.random)?.ids.length, 3);
  });

  it("keeps the right answer right when the choices are shuffled", () => {
    for (let tries = 0; tries < 50; tries += 1) {
      const question = withShuffledChoices({text: "Placeholder", choices: ["A", "B", "C", "D"], answer: 2}, Math.random);
      assert.equal(question.choices[question.answer], "C");
      assert.deepEqual([...question.choices].sort(), ["A", "B", "C", "D"]);
    }
  });
});

describe("winners and wording", () => {
  it("gives the win to the most right answers, and shares a tie", () => {
    const scores = {ann: 7, ben: 9, cat: 9, dan: 0};
    assert.deepEqual(winnersOf(["cat", "ann", "ben", "dan"], scores), ["cat", "ben"]);
    assert.deepEqual(winnersOf(["ann"], scores), ["ann"]);
    assert.deepEqual(winnersOf(["dan"], scores), ["dan"]);
    assert.deepEqual(winnersOf([], {}), []);
  });

  it("uses the exact words", () => {
    assert.equal(resultText(["Logan"], 8), "Logan won Trivia with 8 out of 10");
    assert.equal(resultText(["Logan", "Brenda"], 8), "Logan and Brenda tied at Trivia with 8 out of 10");
    assert.equal(resultText(["Logan", "Brenda", "Kraig"], 8), "Logan, Brenda and Kraig tied at Trivia with 8 out of 10");
    assert.equal(resultText([""], 8), "Someone won Trivia with 8 out of 10");
    assert.equal(cardText("Logan"), "Logan started Trivia. Update Yak Yak to play.");
  });
});

describe("startGame", () => {
  it("gives the starter no place, and a day to play", async () => {
    const {state, start} = fakeStore();
    assert.deepEqual(await start(), contract.startGame.reply);
    assert.deepEqual(state.game?.playerIds, []);
    assert.equal(state.game?.finishBy, START + GAME_LENGTH_MS);
  });

  it("is refused without someone to play with", async () => {
    await refused(fakeStore({members: ["ann"]}).start(), "nobodyToPlay");
    await refused(fakeStore({members: ["ann", "ben"], chat: {isGroup: false}, deleted: ["ben"]}).start(), "nobodyToPlay");
  });

  it("is refused in a 1:1 chat with a block either way, but not in a group", async () => {
    for (const blocks of [{ann: ["ben"]}, {ben: ["ann"]}] as Array<Record<string, string[]>>) {
      await refused(fakeStore({members: ["ann", "ben"], chat: {isGroup: false}, blocks}).start(), "unavailable");
      await fakeStore({members: ["ann", "ben"], blocks}).start();
    }
    assert.doesNotMatch(contract.refusals.unavailable, /block/i);
  });

  it("is refused for outsiders, deleted accounts and signed-out callers", async () => {
    await rejectsWith(fakeStore().start("eve"), "permission-denied");
    await rejectsWith(fakeStore({deleted: ["ann"]}).start(), "permission-denied");
    await rejectsWith(handleStartGame({auth: null, data: {}}, fakeStore().deps), "unauthenticated");
  });

  it("is refused without a kind and a level that exist", async () => {
    for (const request of [{kind: "chess", level: "easy"}, {level: "easy"}, {kind: "trivia"},
      ...["", "Easy", "expert", "toString", 1, null, ["easy"]].map((level) => ({kind: "trivia", level}))]) {
      const {state, deps} = fakeStore();
      await rejectsWith(handleStartGame(as("ann", request), deps), "invalid-argument");
      assert.equal(state.game, undefined);
    }
  });

  it("asks only questions of its level, or 3 easy, 4 medium and 3 hard ones in that order", async () => {
    const {state, start} = fakeStore();
    for (const level of ["easy", "medium", "hard", "mixed"]) {
      await start("ann", level);
    }
    assert.deepEqual(state.levels, ["easy", "medium", "hard", "mixed"]);
    assert.deepEqual(state.asked.map(difficultiesOf), [
      ...["easy", "medium", "hard"].map((difficulty) => Array(10).fill(difficulty)),
      ["easy", "easy", "easy", "medium", "medium", "medium", "medium", "hard", "hard", "hard"],
    ]);
  });

  it("repeats no question of a difficulty until the chat has had them all, whatever it plays in between", async () => {
    const {state, start} = fakeStore({bankSizes: {easy: 20, medium: 20, hard: 20}});
    for (const level of ["easy", "mixed", "hard", "medium", "mixed", "easy", "hard", "medium"]) {
      state.now += GAME_LENGTH_MS;
      await start("ann", level);
    }
    for (const difficulty of ["easy", "medium", "hard"]) {
      const asked = state.asked.flat().filter((id) => id.startsWith(difficulty));
      assert.ok(asked.length > 20);
      assert.equal(new Set(asked.slice(0, 20)).size, 20, difficulty);
      // Then the ones it had longest ago.
      assert.deepEqual(asked.slice(20), asked.slice(0, asked.length - 20));
    }
  });

  it("leaves the history of a difficulty it doesn't use as it was", async () => {
    const {state, start} = fakeStore();
    // Also a question that is gone by now, which only a medium game would forget.
    state.history = {easy: [], medium: ["medium-4", "gone"], hard: ["hard-2"]};
    await start("ann", "easy");
    assert.deepEqual(state.history, {easy: state.asked[0], medium: ["medium-4", "gone"], hard: ["hard-2"]});
  });

  it("needs enough questions of every difficulty in the level, and no others", async () => {
    const cases: Array<[Partial<Record<Difficulty, number>>, string[], string[]]> = [
      [{easy: 9}, ["easy"], ["medium", "hard", "mixed"]],
      [{easy: 2}, ["easy", "mixed"], ["medium", "hard"]],
      [{medium: 3}, ["medium", "mixed"], ["easy", "hard"]],
      [{hard: 2}, ["hard", "mixed"], ["easy", "medium"]],
      [{easy: 3, medium: 4, hard: 3}, ["easy", "medium", "hard"], ["mixed"]],
    ];
    for (const [bankSizes, tooFew, enough] of cases) {
      const {state, start} = fakeStore({bankSizes});
      for (const level of tooFew) {
        await refused(start("ann", level), "notReady");
      }
      assert.equal(state.game, undefined);
      for (const level of enough) {
        await start("ann", level);
      }
      assert.deepEqual(state.levels, enough);
    }
  });

  it("allows 10 an hour, counting only games that started", async () => {
    const {state, start} = fakeStore({members: ["ann"]});
    await refused(start(), "nobodyToPlay");
    state.chat.memberIds = ["ann", "ben"];
    for (let count = 0; count < 10; count += 1) {
      await start();
    }
    await rejectsWith(start(), "resource-exhausted");
    await start("ben");
    state.now += 60 * 60 * 1000;
    await start();
    assert.equal(new Set(state.asked.slice(0, 10).flat()).size, 100);
  });
});

describe("joinGame", () => {
  it("gives a whole chat of 16 the same questions without the answers, and a 17th person nothing", async () => {
    const store = await started({members: people(16)});
    for (const uid of people(16)) {
      assert.deepEqual(await store.join(uid), contract.joinGame.replyBeforePlaying);
    }
    // p0 left and p16 came instead.
    store.state.chat.memberIds = people(17).slice(1);
    await refused(store.join("p16"), "full");
    // Someone with a place isn't told it's full, and takes no second one.
    assert.deepEqual(await store.join("p1"), contract.joinGame.replyBeforePlaying);
    assert.deepEqual(store.state.game?.playerIds, people(16));
  });

  it("gives the first result to someone who has played", async () => {
    const store = await started({members: ["ann", "ben"]});
    await store.play("ann", 8);
    await store.play("ben", 6);
    assert.deepEqual(await store.join("ann"), contract.joinGame.replyAfterPlaying);
  });

  it("is refused for outsiders, former members and deleted accounts", async () => {
    const store = await started();
    await store.play("cat");
    store.state.chat.memberIds = ["ann", "ben"];
    store.state.deleted = ["ben"];
    for (const uid of ["eve", "cat", "ben"]) {
      await rejectsWith(store.join(uid), "permission-denied");
      await rejectsWith(store.submit(uid), "permission-denied");
    }
  });

  it("is refused once the card is deleted or the 1:1 chat is blocked", async () => {
    const store = await started({members: ["ann", "ben"], chat: {isGroup: false}});
    await store.join("ann");
    store.state.blocks = {ben: ["ann"]};
    await refused(store.join("ann"), "unavailable");
    await refused(store.submit("ann"), "unavailable");
    store.state.blocks = {};
    await store.submit("ann");
    store.state.card!.deleted = true;
    await refused(store.join("ann"), "deleted");
    await refused(store.submit("ann"), "deleted");
    store.state.card = undefined;
    await refused(store.join("ben"), "deleted");
  });
});

describe("submitGame", () => {
  it("scores the answers once", async () => {
    const store = await started();
    await store.join("ann");
    await store.join("ben");
    assert.deepEqual(
      await handleSubmitGame({auth: {uid: "ann"}, data: contract.submitGame.request}, store.deps),
      contract.submitGame.reply,
    );
    const again = await store.submit("ann", 10);
    assert.equal(again.result.score, 8);
    assert.deepEqual(again.result.picks, contract.submitGame.request.answers);
  });

  it("needs a place and 10 whole numbers from 0 to 3", async () => {
    const store = await started();
    await refused(store.submit("ann"), "notJoined");
    await store.join("ann");
    for (const bad of [answers(10).slice(1), [...answers(9).slice(1), 4], [...answers(9).slice(1), 0.5], "0123012301", undefined]) {
      await rejectsWith(handleSubmitGame(as("ann", {answers: bad}), store.deps), "invalid-argument");
    }
    assert.deepEqual(store.state.game?.playedIds, []);
  });

  it("still counts after 24 hours until the game is ended, and not after", async () => {
    const store = await started();
    await store.join("ann");
    await store.join("ben");
    store.state.now += GAME_LENGTH_MS + 60_000;
    await store.submit("ann");
    await finishDueGame("chat1", "game1", store.deps);
    await refused(store.submit("ben"), "ended");
    await refused(store.join("cat"), "ended");
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });
});

describe("ending a game", () => {
  it("ends with the last member of a small chat, who isn't notified", async () => {
    const store = await started();
    assert.equal((await store.play("ann", 8)).result.finished, false);
    await store.play("ben", 8);
    assert.deepEqual(store.state.announced, []);
    const last = await store.play("cat", 5);
    assert.equal(last.result.finished, true);
    assert.equal(store.state.game?.finishBy, undefined);
    assert.deepEqual(store.state.announced, [{
      chatId: "chat1", gameId: "game1", title: "Family", recipients: ["ann", "ben"], winners: ["ann", "ben"], score: 8,
    }]);
    // The reply may have been lost, so the player who ended it gets the result again, quietly.
    assert.deepEqual(await store.submit("cat"), last);
    assert.equal(store.state.announced.length, 1);
  });

  it("waits for everyone in a chat of 16", async () => {
    const store = await started({members: people(16)});
    for (const uid of people(15)) {
      assert.equal((await store.play(uid)).result.finished, false);
    }
    assert.equal((await store.play("p15")).result.finished, true);
  });

  it("follows people who come and go", () => {
    // p0 left without playing and p16 came instead: the rest have played, and no place is free.
    assert.equal(canSomeoneStillPlay(people(17).slice(1), people(16), people(16).slice(1)), false);
    // A chat that shrank to people who have all played, and one that grew by someone who can still join.
    assert.equal(canSomeoneStillPlay(people(7), people(7), people(7)), false);
    assert.equal(canSomeoneStillPlay(people(9), people(6), people(6)), true);
  });

  it("stops waiting for a 1:1 partner who deleted their account", async () => {
    const store = await started({members: ["ann", "ben"], chat: {isGroup: false, title: undefined}});
    store.state.deleted = ["ben"];
    assert.equal((await store.play("ann")).result.finished, true);
    assert.deepEqual(store.state.announced[0].recipients, []);
  });

  it("tells those who played, are still there and didn't mute the chat", async () => {
    const store = await started({members: ["ann", "ben", "cat", "dan", "eve"], chat: {mutedBy: {ben: true}}});
    for (const uid of ["ann", "ben", "cat"]) {
      await store.play(uid);
    }
    await store.join("dan");
    store.state.chat.memberIds = ["ann", "ben", "dan", "eve"];
    store.state.now += GAME_LENGTH_MS;
    const ending = await finishDueGame("chat1", "game1", store.deps);
    assert.deepEqual(ending?.recipients, ["ann"]);
    // Someone who left can still have won.
    assert.deepEqual(ending?.winners, ["ann", "ben", "cat"]);
    assert.equal(await finishDueGame("chat1", "game1", store.deps), undefined);
  });

  it("leaves a game alone until its time is up", async () => {
    const store = await started();
    await store.play("ann");
    store.state.now += GAME_LENGTH_MS - 60_000;
    assert.equal(await finishDueGame("chat1", "game1", store.deps), undefined);
    assert.equal(store.state.game?.status, "open");
  });

  it("ends quietly when nobody played, the card is deleted or the 1:1 chat is blocked", async () => {
    const cases: Array<[boolean, (state: ReturnType<typeof fakeStore>["state"]) => void]> = [
      [false, () => {}],
      [true, (state) => { state.card!.deleted = true; }],
      [true, (state) => { state.blocks = {ben: ["ann"]}; }],
    ];
    for (const [someonePlayed, change] of cases) {
      const store = await started({members: ["ann", "ben"], chat: {isGroup: false}});
      if (someonePlayed) {
        await store.play("ann");
      }
      change(store.state);
      store.state.now += GAME_LENGTH_MS;
      assert.equal(await finishDueGame("chat1", "game1", store.deps), undefined);
      assert.equal(store.state.game?.status, "finished");
    }
  });

  it("calls the result of a 1:1 chat Trivia", async () => {
    const store = await started({members: ["ann", "ben"], chat: {isGroup: false, title: undefined}});
    await store.play("ann");
    await store.play("ben");
    assert.equal(store.state.announced[0].title, "Trivia");
  });
});
