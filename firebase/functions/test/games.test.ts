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
  handleGuessLinks,
  handleGuessWord,
  handleJoinGame,
  handleStartGame,
  handleSubmitGame,
  pickQuestions,
  resultText,
  winnersOf,
  withShuffledChoices,
  gameDay,
  type DailyGame,
  type LatestKind,
  type Difficulty,
  type GameEnding,
  type GameResult,
  type GameTransaction,
  type Question,
  type QuestionLists,
  type SubmitResult,
} from "../src/games";
import {gemScoreOf} from "../src/gemBlitz";
import {puzzleFor, MAX_MISTAKES} from "../src/links";
import {SPRINT_MS} from "../src/sprint2048";
import {LOBBY_MS} from "../src/lobby";
import {GRACE_MS, IDLE_MS, LIVE_MS, type Bomb} from "../src/wordBomb";
import {handlePlayWordBomb} from "../src/wordBombPlay";
import {ANSWERS} from "../src/wordGuessWords";
import {HUNT_MS, wordsIn} from "../src/wordHunt";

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
const scoreIn = ({result}: {result: SubmitResult}) => ("score" in result ? result.score : undefined);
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
    wordHistory: {words: []} as {words: string[]; latest?: DailyGame},
    /** The word of each game of Word Guess that started. */
    words: [] as string[],
    latest: {} as Partial<Record<LatestKind, DailyGame>>,
    card: undefined as Data | undefined,
    game: undefined as Data | undefined,
    results: undefined as Data | undefined,
    secrets: undefined as Data | undefined,
    announced: [] as GameEnding[],
    /** Which game came of Play Again in which. */
    rematches: {} as Record<string, string>,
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
        getWordHistory: () => read(state.wordHistory),
        getLatest: (_, kind) => read(state.latest[kind]),
        getStartCount: (uid) => read(state.startCounts[uid]),
        createGame: (game) => {
          const {kind, starterUid, finishBy} = game;
          writes.push(() => {
            state.card = {senderId: starterUid};
            state.game = {kind, status: "open", playerIds: [], playedIds: [], finishBy: finishBy.getTime()};
            if (game.kind === "wordBomb") {
              state.game.bomb = game.bomb;
              return;
            }
            if (game.kind === "wordGuess") {
              state.words.push(game.word);
              state.results = {word: game.word, patterns: {}};
              state.secrets = {word: game.word, guesses: {}};
              return;
            }
            if (game.kind === "gemBlitz") {
              state.results = {seed: game.seed, scores: {}};
              state.secrets = {seed: game.seed};
              return;
            }
            if (game.kind === "wordHunt") {
              state.results = {grid: game.grid, scores: {}, bestWords: {}};
              state.secrets = {grid: game.grid, startedAt: {}, words: {}};
              return;
            }
            if (game.kind === "links") {
              const {groups, words} = game;
              state.results = {groups, patterns: {}, seconds: {}};
              state.secrets = {groups, words, startedAt: {}, guesses: {}};
              return;
            }
            if (game.kind === "sprint2048") {
              state.results = {seed: game.seed, scores: {}, topTiles: {}};
              state.secrets = {seed: game.seed, startedAt: {}};
              return;
            }
            if (game.kind === "sudokuMini") {
              const {puzzle, solution} = game;
              state.results = {puzzle, solution, seconds: {}, mistakes: {}, hints: {}};
              state.secrets = {puzzle, solution, startedAt: {}};
              return;
            }
            if (game.kind === "quickDraw") {
              throw new Error("quickDraw.test.ts has its own store.");
            }
            const {questions} = game;
            state.asked.push(asking);
            state.levels.push(game.level);
            state.results = {questions, scores: {}};
            state.secrets = {questions, picks: {}};
          });
          return "game1";
        },
        setHistory: (_, lists) => writes.push(() => { state.history = {...state.history, ...lists}; }),
        setStartCount: (uid, count) => writes.push(() => { state.startCounts[uid] = {...count}; }),
        setRematch: (_, gameId, rematchGameId) => writes.push(() => { state.rematches[gameId] = rematchGameId; }),
        addPlayer: (_chat, _game, uid) => change("game", (game) => ({playerIds: [...game.playerIds as string[], uid]})),
        saveAnswers: (_chat, _game, uid, picks, score) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", (results) => ({scores: {...results.scores as Data, [uid]: score}}));
          change("secrets", (secrets) => ({picks: {...secrets.picks as Data, [uid]: picks}}));
        },
        setWordHistory: (_, words, latest) => writes.push(() => { state.wordHistory = {words, latest}; }),
        saveGuesses: (_chat, _game, uid, guesses) => {
          change("secrets", (secrets) => ({guesses: {...secrets.guesses as Data, [uid]: guesses}}));
        },
        savePattern: (_chat, _game, uid, marks) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", (results) => ({patterns: {...results.patterns as Data, [uid]: marks}}));
        },
        setLatest: (_, kind, latest) => writes.push(() => { state.latest[kind] = latest; }),
        saveScore: (_chat, _game, uid, score) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", (results) => ({scores: {...results.scores as Data, [uid]: score}}));
        },
        saveStart: (_chat, _game, uid, startedAt) => {
          change("secrets", (secrets) => ({startedAt: {...secrets.startedAt as Data, [uid]: startedAt}}));
        },
        saveHunt: (_chat, _game, uid, {words, score, bestWord}) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", ({scores, bestWords}) => ({
            scores: {...scores as Data, [uid]: score},
            bestWords: {...bestWords as Data, ...(bestWord ? {[uid]: bestWord} : {})},
          }));
          change("secrets", (secrets) => ({words: {...secrets.words as Data, [uid]: words}}));
        },
        saveLinksGuesses: (_chat, _game, uid, guesses) => {
          change("secrets", (secrets) => ({guesses: {...secrets.guesses as Data, [uid]: guesses}}));
        },
        saveLinks: (_chat, _game, uid, marks, taken) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", ({patterns, seconds}) => ({
            patterns: {...patterns as Data, [uid]: marks}, seconds: {...seconds as Data, [uid]: taken},
          }));
        },
        saveSprint: (_chat, _game, uid, {score, topTile}) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", ({scores, topTiles}) => ({
            scores: {...scores as Data, [uid]: score}, topTiles: {...topTiles as Data, [uid]: topTile},
          }));
        },
        saveSudoku: (_chat, _game, uid, solve) => {
          change("game", (game) => ({playedIds: [...game.playedIds as string[], uid]}));
          change("results", ({seconds, mistakes, hints}) => ({
            seconds: {...seconds as Data, [uid]: solve.seconds},
            mistakes: {...mistakes as Data, [uid]: solve.mistakes},
            hints: {...hints as Data, [uid]: solve.hints},
          }));
        },
        saveBomb: (_chat, _game, {finishBy, ...fields}) => change("game", () => ({
          ...fields, ...(finishBy ? {finishBy: finishBy.getTime()} : {}),
        })),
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
  const startWord = (uid = "ann") => handleStartGame(as(uid, {kind: "wordGuess"}), deps);
  const guess = (uid: string, word: string, turn: number) => handleGuessWord(as(uid, {guess: word, turn}), deps);
  /** Joins and makes these guesses. Returns the last reply. */
  const guessAll = async (uid: string, words: string[]) => {
    await join(uid);
    let reply: Awaited<ReturnType<typeof guess>> | undefined;
    for (const [turn, word] of words.entries()) {
      reply = await guess(uid, word, turn);
    }
    return reply!;
  };
  return {state, deps, start, join, submit, play, startWord, guess, guessAll};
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
    assert.equal(error.message, contract.refusals[reason] ?? contract.wordBomb.refusals[reason]);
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

describe("Play Again", () => {
  // The emulator tests have more than one game, so the rest is there.
  const again = (store: ReturnType<typeof fakeStore>, uid: string, data: Data) => (
    handleStartGame(as(uid, {rematchOf: "game1", ...data}), store.deps)
  );
  const TRIVIA = {kind: "trivia", level: "easy"};

  it("needs a game that is over for the caller", async () => {
    const store = await started();
    await rejectsWith(again(store, "ann", TRIVIA), "failed-precondition");
    await store.play("ann");
    await rejectsWith(again(store, "ben", TRIVIA), "failed-precondition");
    assert.deepEqual(store.state.rematches, {});
    await again(store, "ann", TRIVIA);
    assert.deepEqual(Object.keys(store.state.rematches), ["game1"]);
  });

  it("isn't there for games there is one of a day, or as another kind", async () => {
    const store = await started();
    await store.play("ann");
    for (const kind of ["wordGuess", "links", "sudokuMini", "gemBlitz"]) {
      await rejectsWith(again(store, "ann", {kind}), "invalid-argument");
    }
    await rejectsWith(again(store, "ann", {...TRIVIA, rematchOf: "a/b"}), "invalid-argument");
  });

  it("follows the same rules as starting a game", async () => {
    const store = await started();
    await store.play("ann");
    await rejectsWith(again(store, "eve", TRIVIA), "permission-denied");
    store.state.card = {deleted: true};
    await refused(again(store, "ann", TRIVIA), "deleted");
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
    assert.equal((again.result as GameResult).score, 8);
    assert.deepEqual((again.result as GameResult).picks, contract.submitGame.request.answers);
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
      kind: "trivia", chatId: "chat1", gameId: "game1", title: "Family", recipients: ["ann", "ben"], winners: ["ann", "ben"], score: 8,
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

const word = contract.wordGuess;
const MISSES = Array<string>(6).fill("crane");

/** A game with the secret word of the examples. */
async function startedWord(options: Parameters<typeof fakeStore>[0] = {}) {
  const store = fakeStore(options);
  await store.startWord((options.members ?? ["ann"])[0]);
  store.state.results!.word = "apple";
  store.state.secrets!.word = "apple";
  return store;
}

describe("Daily Word", () => {
  it("starts without questions, and lets no wrong guess at the kind through", async () => {
    const {state, startWord} = fakeStore({bankSizes: {easy: 0, medium: 0, hard: 0}});
    assert.deepEqual(await startWord(), word.startGame.reply);
    assert.equal(state.game?.finishBy, START + GAME_LENGTH_MS);
    assert.deepEqual(state.game?.playerIds, []);
    await refused(fakeStore({members: ["ann"]}).startWord(), "nobodyToPlay");
    await refused(
      fakeStore({members: ["ann", "ben"], chat: {isGroup: false}, blocks: {ben: ["ann"]}}).startWord(), "unavailable",
    );
    await rejectsWith(fakeStore().startWord("eve"), "permission-denied");
  });

  it("shares the limit of 10 games an hour with Trivia", async () => {
    const {start, startWord} = fakeStore();
    await startWord();
    for (let count = 0; count < 9; count += 1) {
      await start();
    }
    await rejectsWith(start(), "resource-exhausted");
    const other = fakeStore();
    for (let count = 0; count < 10; count += 1) {
      await other.start();
    }
    await rejectsWith(other.startWord(), "resource-exhausted");
  });

  it("changes the day at midnight in Denver, in winter and summer", () => {
    assert.equal(gameDay(new Date("2026-01-02T06:59:59Z")), "2026-01-01");
    assert.equal(gameDay(new Date("2026-01-02T07:00:00Z")), "2026-01-02");
    assert.equal(gameDay(new Date("2026-07-02T05:59:59Z")), "2026-07-01");
    assert.equal(gameDay(new Date("2026-07-02T06:00:00Z")), "2026-07-02");
  });

  it("gives a chat one game a day, and that one again to whoever asks for another", async () => {
    const store = await startedWord({members: ["ann", "ben"]});
    const {state, startWord} = store;
    assert.deepEqual(state.wordHistory.latest, {day: "2026-01-01", gameId: "game1"});
    // More often than the limit of games an hour, which this doesn't count toward.
    for (let count = 0; count < 12; count += 1) {
      assert.deepEqual(await startWord("ben"), word.startGame.replyWhenStarted);
    }
    assert.equal(state.startCounts.ben, undefined);
    await store.guessAll("ann", ["apple"]);
    assert.deepEqual(await startWord("ann"), word.startGame.replyWhenPlayed);
    assert.deepEqual(await startWord("ben"), word.startGame.replyWhenStarted);
    await store.guessAll("ben", ["apple"]);
    assert.equal(state.game?.status, "finished");
    assert.deepEqual(await startWord("ben"), word.startGame.replyWhenPlayed);
    // Someone who came after it ended can't play it either.
    state.chat.memberIds = ["ann", "ben", "cat"];
    assert.deepEqual(await startWord("cat"), word.startGame.replyWhenPlayed);
    assert.equal(state.words.length, 1);

    state.now = Date.parse("2026-01-02T06:59:59Z");
    assert.deepEqual(await startWord(), word.startGame.replyWhenPlayed);
    state.now += 1000;
    assert.deepEqual(await startWord(), word.startGame.reply);
    assert.equal(new Set(state.words).size, 2);
  });

  it("still keeps outsiders and blocked people out of today's game", async () => {
    const {state, startWord} = await startedWord({members: ["ann", "ben"], chat: {isGroup: false}});
    await rejectsWith(startWord("eve"), "permission-denied");
    state.blocks = {ben: ["ann"]};
    await refused(startWord(), "unavailable");
  });

  it("starts another one after a deleted card only if nobody had tapped Play", async () => {
    const {state, startWord, join} = await startedWord();
    state.card!.deleted = true;
    assert.deepEqual(await startWord("ben"), word.startGame.reply);
    assert.equal(state.words.length, 2);
    await join("ann");
    state.card!.deleted = true;
    await assert.rejects(startWord("ben"), (error: unknown) => (
      error instanceof HttpsError && error.code === "failed-precondition" && /deleted.*tomorrow/.test(error.message)
    ));
    assert.equal(state.words.length, 2);
    state.now += GAME_LENGTH_MS;
    assert.deepEqual(await startWord("ben"), word.startGame.reply);
  });

  it("starts one in a chat whose history is from before there was one a day", async () => {
    const {state, startWord} = fakeStore();
    state.wordHistory = {words: [ANSWERS[0]]};
    assert.deepEqual(await startWord(), word.startGame.reply);
    assert.notEqual(state.words[0], ANSWERS[0]);
    assert.equal(state.wordHistory.latest?.gameId, "game1");
  });

  it("gives a chat no word twice until it has had them all, then the one used longest ago", async () => {
    const {state, startWord} = fakeStore();
    for (let count = 0; count < ANSWERS.length + 2; count += 1) {
      state.now += GAME_LENGTH_MS;
      await startWord();
    }
    assert.equal(new Set(state.words.slice(0, ANSWERS.length)).size, ANSWERS.length);
    assert.deepEqual(state.words.slice(ANSWERS.length), state.words.slice(0, 2));
  });

  it("goes from an empty board to the result, in the agreed shapes", async () => {
    const store = await startedWord();
    assert.deepEqual(await store.join("ann"), word.joinGame.replyBeforeGuessing);
    const send = (data: Data) => handleGuessWord({auth: {uid: "ann"}, data}, store.deps);
    assert.deepEqual(await send(word.guessWord.request), word.guessWord.reply);
    // Closed and opened again.
    assert.deepEqual(await store.join("ann"), word.joinGame.replyWhileGuessing);
    assert.deepEqual(store.state.game?.playedIds, []);
    assert.deepEqual(store.state.results?.patterns, {});
    assert.deepEqual(await send(word.guessWord.lastRequest), word.guessWord.lastReply);
    store.state.chat.memberIds = ["ann", "ben"];
    await store.guessAll("ben", MISSES);
    assert.deepEqual(await store.join("ann"), word.joinGame.replyAfterPlaying);
    assert.deepEqual(store.state.results, word.results);
  });

  it("tells nobody the word or how others are doing before they are done", async () => {
    const store = await startedWord();
    await store.guessAll("ann", ["paper", "apple"]);
    const replies = [await store.join("ben")];
    for (let turn = 0; turn < 5; turn += 1) {
      replies.push(await store.guess("ben", "crane", turn));
    }
    for (const reply of replies) {
      assert.deepEqual(Object.keys(reply), ["board"]);
      assert.doesNotMatch(JSON.stringify(reply), /apple|paper|ann/);
    }
    assert.ok("result" in await store.guess("ben", "crane", 5));
  });

  it("refuses what isn't a word without using a guess", async () => {
    const store = await startedWord();
    await store.join("ann");
    await refused(store.guess("ann", "zzzzz", 0), "notAWord");
    for (const guess of ["", "appl", "apples", "APPLE", "app e", "äpple", 5, null, ["apple"]]) {
      await rejectsWith(handleGuessWord(as("ann", {guess, turn: 0}), store.deps), "invalid-argument");
    }
    for (const turn of [undefined, -1, 0.5, "0"]) {
      await rejectsWith(handleGuessWord(as("ann", {guess: "apple", turn}), store.deps), "invalid-argument");
    }
    assert.deepEqual(store.state.secrets?.guesses, {});
  });

  it("counts a guess once when it is sent again or another phone was faster", async () => {
    const store = await startedWord();
    await store.join("ann");
    const first = await store.guess("ann", "paper", 0);
    assert.deepEqual(await store.guess("ann", "paper", 0), first);
    assert.deepEqual(await store.guess("ann", "crane", 0), first);
    assert.deepEqual(await store.guess("ann", "crane", 4), first);
    const last = await store.guess("ann", "apple", 1);
    assert.deepEqual(await store.guess("ann", "apple", 1), last);
    assert.deepEqual(await store.guess("ann", "crane", 2), last);
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });

  it("needs a place, and the right function for the kind of game", async () => {
    const store = await startedWord();
    await refused(store.guess("ann", "apple", 0), "notJoined");
    await store.join("ann");
    await rejectsWith(store.submit("ann"), "invalid-argument");
    const trivia = await started();
    await trivia.join("ann");
    await rejectsWith(trivia.guess("ann", "apple", 0), "invalid-argument");
  });

  it("is refused once it ended, its card is deleted or the chat is blocked", async () => {
    const store = await startedWord({members: ["ann", "ben"], chat: {isGroup: false}});
    await store.guessAll("ann", ["paper"]);
    store.state.blocks = {ben: ["ann"]};
    await refused(store.guess("ann", "apple", 1), "unavailable");
    store.state.blocks = {};
    store.state.card!.deleted = true;
    await refused(store.guess("ann", "apple", 1), "deleted");
    store.state.card!.deleted = false;
    store.state.now += GAME_LENGTH_MS;
    assert.equal(await finishDueGame("chat1", "game1", store.deps), undefined, "nobody was done");
    await refused(store.guess("ann", "apple", 1), "ended");
    await refused(store.join("ann"), "ended");
  });

  it("ends with the last player and announces the fewest guesses", async () => {
    const store = await startedWord({chat: {mutedBy: {ben: true}}});
    await store.guessAll("ann", ["paper", "apple"]);
    await store.guessAll("ben", MISSES);
    assert.deepEqual(store.state.announced, []);
    const last = await store.guessAll("cat", ["crane", "paper", "apple"]);
    assert.ok("result" in last && last.result.finished);
    assert.deepEqual(store.state.announced, [{
      kind: "wordGuess", chatId: "chat1", gameId: "game1", title: "Family", recipients: ["ann"], winners: ["ann"], score: 2,
    }]);
    assert.deepEqual(await store.guess("cat", "apple", 2), last);
    assert.equal(store.state.announced.length, 1);
  });

  it("announces a game nobody solved, under its own name in a 1:1 chat", async () => {
    const store = await startedWord({members: ["ann", "ben"], chat: {isGroup: false, title: undefined}});
    await store.guessAll("ann", MISSES);
    store.state.now += GAME_LENGTH_MS;
    const ending = await finishDueGame("chat1", "game1", store.deps);
    assert.deepEqual([ending?.title, ending?.recipients, ending?.winners], ["Daily Word", ["ann"], []]);
  });
});

describe("Gem Blitz", () => {
  const gems = contract.gemBlitz;
  const {seed} = gems.joinGame.replyBeforePlaying;
  const {moves, score} = gems.submitGame.request;
  /** Leads to the seed of the examples. */
  const random = () => (seed + 0.5) / 2 ** 32;
  const startGems = (store: ReturnType<typeof fakeStore>, uid = "ann") => (
    handleStartGame(as(uid, {kind: "gemBlitz"}), {...store.deps, random})
  );
  const startedGems = async (options: Parameters<typeof fakeStore>[0] = {}) => {
    const store = fakeStore(options);
    await startGems(store);
    return store;
  };
  const send = (store: ReturnType<typeof fakeStore>, uid: string, data: Data = {moves, score}) => (
    handleSubmitGame(as(uid, data), store.deps)
  );

  it("goes from the seed to the result, in the agreed shapes", async () => {
    // Without any Trivia questions.
    const store = fakeStore({members: ["ann", "ben"], bankSizes: {easy: 0, medium: 0, hard: 0}});
    assert.deepEqual(await handleStartGame({auth: {uid: "ann"}, data: gems.startGame.request}, {...store.deps, random}), gems.startGame.reply);
    assert.deepEqual(store.state.results, gems.newResults);
    assert.equal(store.state.game?.finishBy, START + GAME_LENGTH_MS);
    assert.deepEqual(await store.join("ann"), gems.joinGame.replyBeforePlaying);
    assert.deepEqual(await store.join("ben"), gems.joinGame.replyBeforePlaying);
    assert.deepEqual(await handleSubmitGame({auth: {uid: "ann"}, data: gems.submitGame.request}, store.deps), gems.submitGame.reply);
    // Ben still sees nothing of Ann's score.
    assert.deepEqual(await store.join("ben"), gems.joinGame.replyBeforePlaying);
    store.state.results!.scores = gems.results.scores;
    store.state.game = {...store.state.game, playedIds: ["ann", "ben"], status: "finished"};
    assert.deepEqual(await store.join("ann"), gems.joinGame.replyAfterPlaying);
  });

  it("works out the score itself, and counts it once", async () => {
    const store = await startedGems();
    await store.join("ann");
    const {result} = await send(store, "ann", {moves, score: 999_999});
    assert.equal(scoreIn({result}), gemScoreOf(seed, moves));
    assert.equal(scoreIn({result}), score);
    assert.deepEqual(await send(store, "ann", {moves: [], score: 1}), {result});
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });

  it("refuses moves that don't fit, and keeps the place for another try", async () => {
    const store = await startedGems();
    await refused(send(store, "ann"), "notJoined");
    await store.join("ann");
    for (const wrong of [undefined, [], moves.slice(1), [...moves].reverse(), Array(20).fill(127)]) {
      await rejectsWith(send(store, "ann", {moves: wrong, score}), "invalid-argument");
    }
    await rejectsWith(store.submit("ann"), "invalid-argument");
    await rejectsWith(store.guess("ann", "apple", 0), "invalid-argument");
    assert.deepEqual(store.state.game?.playedIds, []);
    await send(store, "ann");
  });

  it("gives a chat one game a day, apart from Daily Word", async () => {
    const store = await startedGems({members: ["ann", "ben"]});
    assert.deepEqual(store.state.latest.gemBlitz, {day: "2026-01-01", gameId: "game1"});
    assert.deepEqual(await startGems(store, "ben"), gems.startGame.replyWhenStarted);
    await store.join("ann");
    await send(store, "ann");
    assert.deepEqual(await startGems(store, "ann"), gems.startGame.replyWhenPlayed);
    assert.deepEqual(await startGems(store, "ben"), gems.startGame.replyWhenStarted);
    store.state.card!.deleted = true;
    await assert.rejects(startGems(store), /Today's Gem Blitz was deleted/);
    assert.deepEqual(await store.startWord(), {gameId: "game1"});
    store.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await startGems(store), gems.startGame.reply);
  });

  it("is refused once it ended, its card is deleted or the chat is blocked", async () => {
    const store = await startedGems({members: ["ann", "ben"], chat: {isGroup: false}});
    await store.join("ann");
    store.state.blocks = {ben: ["ann"]};
    await refused(send(store, "ann"), "unavailable");
    await refused(startGems(store), "unavailable");
    store.state.blocks = {};
    store.state.game!.status = "finished";
    await refused(send(store, "ann"), "ended");
    store.state.card!.deleted = true;
    await refused(send(store, "ann"), "deleted");
  });

  it("announces the winners when the last one has played or the day is over", async () => {
    const store = await startedGems({members: ["ann", "ben"], chat: {title: undefined}});
    for (const uid of ["ann", "ben"]) {
      await store.join(uid);
      await send(store, uid);
    }
    const ending = {kind: "gemBlitz", chatId: "chat1", gameId: "game1", title: "Gem Blitz", score};
    assert.deepEqual(store.state.announced, [{...ending, recipients: ["ann"], winners: ["ann", "ben"]}]);

    const late = await startedGems({chat: {title: undefined}});
    await late.join("ann");
    await send(late, "ann");
    late.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await finishDueGame("chat1", "game1", late.deps), {...ending, recipients: ["ann"], winners: ["ann"]});
  });
});

describe("Word Rush", () => {
  const hunt = contract.wordHunt;
  const {grid} = hunt.newResults;
  const {words, score} = hunt.submitGame.request;
  const startHunt = (store: ReturnType<typeof fakeStore>, uid = "ann") => (
    // In order, every tile would be the last one.
    handleStartGame(as(uid, {kind: "wordHunt"}), {...store.deps, random: Math.random})
  );
  /** A game with the grid of the examples. */
  const startedHunt = async (options: Parameters<typeof fakeStore>[0] = {}) => {
    const store = fakeStore(options);
    await startHunt(store);
    store.state.results!.grid = grid;
    store.state.secrets!.grid = grid;
    return store;
  };
  const send = (store: ReturnType<typeof fakeStore>, uid: string, data: Data = {words, score}) => (
    handleSubmitGame(as(uid, data), store.deps)
  );

  it("starts with a grid that has a lot in it", async () => {
    const store = fakeStore({bankSizes: {easy: 0, medium: 0, hard: 0}});
    assert.deepEqual(await startHunt(store), hunt.startGame.reply);
    const made = store.state.results!.grid as string[];
    assert.deepEqual(store.state.results, {grid: made, scores: {}, bestWords: {}});
    assert.deepEqual(store.state.secrets, {grid: made, startedAt: {}, words: {}});
    assert.equal(made.length, 16);
    assert.ok(wordsIn(made).length > 50);
  });

  it("goes from the grid to the result, in the agreed shapes", async () => {
    const store = await startedHunt({members: ["ann", "ben"]});
    assert.deepEqual(await store.join("ann"), hunt.joinGame.replyBeforePlaying);
    assert.deepEqual(await handleSubmitGame({auth: {uid: "ann"}, data: hunt.submitGame.request}, store.deps), hunt.submitGame.reply);
    // Ben still sees nothing of what Ann found.
    assert.deepEqual(await store.join("ben"), hunt.joinGame.replyBeforePlaying);
    await send(store, "ben", {words: ["tan", "rate"]});
    assert.deepEqual(store.state.results, hunt.results);
    assert.deepEqual(await store.join("ann"), hunt.joinGame.replyAfterPlaying);
  });

  it("lets the time run on from the first call", async () => {
    const store = await startedHunt();
    const msLeft = async (uid: string) => (await store.join(uid) as {msLeft: number}).msLeft;
    assert.equal(await msLeft("ann"), HUNT_MS);
    store.state.now += 30_000;
    assert.equal(await msLeft("ann"), 60_000);
    assert.equal(await msLeft("ben"), HUNT_MS);
    store.state.now += HUNT_MS;
    assert.equal(await msLeft("ann"), 0);
    // What was found in time still counts when it couldn't be sent before.
    assert.equal(scoreIn(await send(store, "ann")), score);
  });

  it("counts only real words, each once, and only the first time", async () => {
    const store = await startedHunt();
    await refused(send(store, "ann"), "notJoined");
    await store.join("ann");
    // Not in the grid, not a word, too short, a word twice, not lowercase.
    const {result} = await send(store, "ann", {words: ["zebra", "tar", "gate", "stl", "at", "tar", "TAN"], score: 999_999});
    assert.deepEqual(result, {score: 100, words: ["tar"], grid, scores: {ann: 100}, bestWords: {ann: "tar"}, finished: false});
    assert.deepEqual(await send(store, "ann"), {result});
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });

  it("counts someone who found nothing, without a best word", async () => {
    const store = await startedHunt();
    await store.join("ann");
    const {result} = await send(store, "ann", {words: [], score: 0});
    assert.deepEqual(result, {score: 0, words: [], grid, scores: {ann: 0}, bestWords: {}, finished: false});
  });

  it("refuses what isn't a list of words", async () => {
    const store = await startedHunt();
    await store.join("ann");
    for (const wrong of [undefined, "star", [1], [null], Array(5001).fill("star")]) {
      await rejectsWith(send(store, "ann", {words: wrong, score}), "invalid-argument");
    }
    await rejectsWith(store.guess("ann", "apple", 0), "invalid-argument");
    assert.deepEqual(store.state.game?.playedIds, []);
  });

  it("gives a chat one game a day, apart from the other games", async () => {
    const store = await startedHunt({members: ["ann", "ben"]});
    assert.deepEqual(store.state.latest, {wordHunt: {day: "2026-01-01", gameId: "game1"}});
    assert.deepEqual(await startHunt(store, "ben"), hunt.startGame.replyWhenStarted);
    await store.join("ann");
    await send(store, "ann");
    assert.deepEqual(await startHunt(store, "ann"), hunt.startGame.replyWhenPlayed);
    store.state.card!.deleted = true;
    await assert.rejects(startHunt(store), /Today's Word Rush was deleted/);
    assert.deepEqual(await store.startWord(), {gameId: "game1"});
    store.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await startHunt(store), hunt.startGame.reply);
  });

  it("announces the winners when the last one has played or the day is over", async () => {
    const store = await startedHunt({members: ["ann", "ben"], chat: {title: undefined}});
    for (const uid of ["ann", "ben"]) {
      await store.join(uid);
      await send(store, uid);
    }
    const ending = {kind: "wordHunt", chatId: "chat1", gameId: "game1", title: "Word Rush", score};
    assert.deepEqual(store.state.announced, [{...ending, recipients: ["ann"], winners: ["ann", "ben"]}]);

    const late = await startedHunt({chat: {title: undefined}});
    await late.join("ann");
    await send(late, "ann");
    late.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await finishDueGame("chat1", "game1", late.deps), {...ending, recipients: ["ann"], winners: ["ann"]});
  });
});

describe("Four of a Kind", () => {
  const links = contract.links;
  const {words, groups} = links.newSecrets as {words: string[]; groups: Array<{name: string; words: string[]}>};
  const startLinks = (store: ReturnType<typeof fakeStore>, uid = "ann") => handleStartGame(as(uid, {kind: "links"}), store.deps);
  /** A game with the puzzle of the examples. */
  const startedLinks = async (options: Parameters<typeof fakeStore>[0] = {}) => {
    const store = fakeStore(options);
    await startLinks(store);
    store.state.results!.groups = groups;
    Object.assign(store.state.secrets!, {groups, words});
    return store;
  };
  const send = (store: ReturnType<typeof fakeStore>, uid: string, four: unknown, turn: number) => (
    handleGuessLinks(as(uid, {words: four, turn}), store.deps)
  );
  /** Joins and sends these tries. Returns the last reply. */
  const sendAll = async (store: ReturnType<typeof fakeStore>, uid: string, tries: string[][]) => {
    await store.join(uid);
    let reply: Awaited<ReturnType<typeof send>> | undefined;
    for (const [turn, four] of tries.entries()) {
      reply = await send(store, uid, four, turn);
    }
    return reply!;
  };
  const allRight = groups.map((group) => group.words);
  /** Four tries with one word of each group. */
  const allWrong = Array.from({length: MAX_MISTAKES}, (_, index) => groups.map((group) => group.words[index]));

  it("starts with the puzzle of the day, the words mixed", async () => {
    const store = fakeStore({bankSizes: {easy: 0, medium: 0, hard: 0}});
    store.deps.random = Math.random;
    assert.deepEqual(await startLinks(store), links.startGame.reply);
    const puzzle = puzzleFor("chat1", "2026-01-01");
    assert.deepEqual(store.state.results, {groups: puzzle, patterns: {}, seconds: {}});
    const {words: mixed, ...secrets} = store.state.secrets!;
    assert.deepEqual(secrets, {groups: puzzle, startedAt: {}, guesses: {}});
    assert.deepEqual([...mixed as string[]].sort(), puzzle.flatMap((group) => group.words).sort());
  });

  it("goes from the board to the result, in the agreed shapes", async () => {
    const store = await startedLinks({members: ["ann", "ben"]});
    assert.deepEqual(await store.join("ann"), links.joinGame.replyBeforeGuessing);
    store.state.now += 30_000;
    assert.deepEqual(await handleGuessLinks({auth: {uid: "ann"}, data: links.guessLinks.request}, store.deps), links.guessLinks.reply);
    store.state.now += 45_999;
    assert.ok("board" in await send(store, "ann", groups[1].words, 1));
    assert.deepEqual(await store.join("ann"), links.joinGame.replyWhileGuessing);
    await send(store, "ann", groups[0].words, 2);
    await send(store, "ann", groups[2].words, 3);
    store.state.now = START + 125_000;
    assert.deepEqual(await handleGuessLinks({auth: {uid: "ann"}, data: links.guessLinks.lastRequest}, store.deps), links.guessLinks.lastReply);
    assert.deepEqual(store.state.secrets!.guesses, links.secrets.guesses);
    // Ben still sees nothing of Ann's, and has a time of their own.
    assert.deepEqual(await store.join("ben"), links.joinGame.replyBeforeGuessing);
    store.state.now += 5000;
    const {result} = await sendAll(store, "ben", allWrong) as unknown as {result: Data};
    assert.deepEqual(result.seconds, {ann: 125, ben: 5});
    assert.equal(result.finished, true);
  });

  it("ends for someone with the fourth mistake", async () => {
    const store = await startedLinks();
    const almost = await sendAll(store, "ann", [allRight[0], ["Twix", "Ear", "Giggle", "Key"],
      ["Twix", "Ear", "Giggle", "Nose"], ["Twix", "Ear", "Giggle", "Onion"]]);
    assert.ok("board" in almost);
    const last = await send(store, "ann", ["Snickers", "Ear", "Giggle", "Onion"], 4);
    assert.deepEqual("result" in last && last.result.patterns, {ann: ["0000", "1323", "1323", "1323", "1323"]});
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
    // Nothing counts after that.
    assert.deepEqual(await send(store, "ann", allRight[1], 5), last);
  });

  it("doesn't count a try twice", async () => {
    const store = await startedLinks();
    const first = await sendAll(store, "ann", [allWrong[0]]);
    // The reply was lost, another phone was faster, or the same four again.
    assert.deepEqual(await send(store, "ann", allWrong[0], 0), first);
    assert.deepEqual(await send(store, "ann", allRight[0], 0), first);
    assert.deepEqual(await send(store, "ann", [...allWrong[0]].reverse(), 1), first);
  });

  it("refuses what isn't four words of the board", async () => {
    const store = await startedLinks();
    await refused(send(store, "ann", allRight[0], 0), "notJoined");
    await store.join("ann");
    await send(store, "ann", allRight[0], 0);
    const [mars] = allRight[0];
    const [twix, snickers, kitkat] = allRight[1];
    for (const wrong of [undefined, "Twix", [], [twix, snickers, kitkat], [twix, twix, snickers, kitkat], [twix, snickers, kitkat, "Ann"],
      [twix, snickers, kitkat, 1], [twix, snickers, kitkat, mars], [...allRight[1], "Ear"]]) {
      await rejectsWith(send(store, "ann", wrong, 1), "invalid-argument");
    }
    await rejectsWith(handleSubmitGame(as("ann", {words: allRight[1]}), store.deps), "invalid-argument");
    await rejectsWith(store.guess("ann", "apple", 1), "invalid-argument");
    assert.equal((store.state.secrets!.guesses as Record<string, unknown[]>).ann.length, 1);
  });

  it("gives a chat one game a day, apart from the other games", async () => {
    const store = await startedLinks({members: ["ann", "ben"]});
    assert.deepEqual(store.state.latest, {links: {day: "2026-01-01", gameId: "game1"}});
    assert.deepEqual(await startLinks(store, "ben"), links.startGame.replyWhenStarted);
    await sendAll(store, "ann", allRight);
    assert.deepEqual(await startLinks(store, "ann"), links.startGame.replyWhenPlayed);
    store.state.card!.deleted = true;
    await assert.rejects(startLinks(store), /Today's Four of a Kind was deleted/);
    store.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await startLinks(store), links.startGame.reply);
  });

  it("announces the winners when the last one has played or the day is over", async () => {
    const store = await startedLinks({members: ["ann", "ben"], chat: {title: undefined}});
    await sendAll(store, "ann", allRight);
    await sendAll(store, "ben", allRight);
    const ending = {kind: "links", chatId: "chat1", gameId: "game1", title: "Four of a Kind", score: 4};
    assert.deepEqual(store.state.announced, [{...ending, recipients: ["ann"], winners: ["ann", "ben"]}]);

    const late = await startedLinks({chat: {title: undefined}});
    await sendAll(late, "ann", allWrong);
    late.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await finishDueGame("chat1", "game1", late.deps), {...ending, recipients: ["ann"], winners: [], score: 0});
  });
});

describe("2048 Sprint", () => {
  const sprint = contract.sprint2048;
  const {seed} = sprint.newResults;
  const {moves, score} = sprint.submitGame.request;
  /** Leads to the seed of the examples. */
  const random = () => (seed + 0.5) / 2 ** 32;
  const startSprint = (store: ReturnType<typeof fakeStore>, uid = "ann") => (
    handleStartGame(as(uid, {kind: "sprint2048"}), {...store.deps, random})
  );
  const startedSprint = async (options: Parameters<typeof fakeStore>[0] = {}) => {
    const store = fakeStore(options);
    await startSprint(store);
    return store;
  };
  const send = (store: ReturnType<typeof fakeStore>, uid: string, data: Data = {moves, score}) => (
    handleSubmitGame(as(uid, data), store.deps)
  );

  it("goes from the seed to the result, in the agreed shapes", async () => {
    // Without any Trivia questions.
    const store = fakeStore({members: ["ann", "ben"], bankSizes: {easy: 0, medium: 0, hard: 0}});
    assert.deepEqual(await handleStartGame({auth: {uid: "ann"}, data: sprint.startGame.request}, {...store.deps, random}), sprint.startGame.reply);
    assert.deepEqual(store.state.results, sprint.newResults);
    assert.deepEqual(await store.join("ann"), sprint.joinGame.replyBeforePlaying);
    assert.deepEqual(store.state.secrets, {seed, startedAt: sprint.secrets.startedAt});
    assert.deepEqual(await handleSubmitGame({auth: {uid: "ann"}, data: sprint.submitGame.request}, store.deps), sprint.submitGame.reply);
    // Ben still sees nothing of what Ann reached.
    assert.deepEqual(await store.join("ben"), sprint.joinGame.replyBeforePlaying);
    await send(store, "ben", {moves: moves.slice(0, 20)});
    assert.deepEqual(store.state.results, sprint.results);
    assert.deepEqual(await store.join("ann"), sprint.joinGame.replyAfterPlaying);
  });

  it("lets the time run on from the first call", async () => {
    const store = await startedSprint();
    const msLeft = async (uid: string) => (await store.join(uid) as {msLeft: number}).msLeft;
    assert.equal(await msLeft("ann"), SPRINT_MS);
    store.state.now += 30_000;
    assert.equal(await msLeft("ann"), SPRINT_MS - 30_000);
    assert.equal(await msLeft("ben"), SPRINT_MS);
    store.state.now += SPRINT_MS;
    assert.equal(await msLeft("ann"), 0);
    // Moves made in time still count when they couldn't be sent before.
    assert.equal(scoreIn(await send(store, "ann")), score);
  });

  it("works out the score itself, and counts it once", async () => {
    const store = await startedSprint();
    await store.join("ann");
    const {result} = await send(store, "ann", {moves, score: 999_999});
    assert.equal(scoreIn({result}), score);
    assert.deepEqual(await send(store, "ann", {moves: [], score: 0}), {result});
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });

  it("refuses moves that don't fit, and keeps the place for another try", async () => {
    const store = await startedSprint();
    await refused(send(store, "ann"), "notJoined");
    await store.join("ann");
    for (const wrong of [undefined, "3", [...moves, 4], Array(100).fill(0), Array(2001).fill(0)]) {
      await rejectsWith(send(store, "ann", {moves: wrong, score}), "invalid-argument");
    }
    await rejectsWith(store.guess("ann", "apple", 0), "invalid-argument");
    assert.deepEqual(store.state.game?.playedIds, []);
    // Nobody has to make a move before the time is up.
    assert.equal(scoreIn(await send(store, "ann", {moves: []})), 0);
  });

  it("gives a chat one game a day, apart from the other games", async () => {
    const store = await startedSprint({members: ["ann", "ben"]});
    assert.deepEqual(store.state.latest, {sprint2048: {day: "2026-01-01", gameId: "game1"}});
    assert.deepEqual(await startSprint(store, "ben"), sprint.startGame.replyWhenStarted);
    await store.join("ann");
    await send(store, "ann");
    assert.deepEqual(await startSprint(store, "ann"), sprint.startGame.replyWhenPlayed);
    store.state.card!.deleted = true;
    await assert.rejects(startSprint(store), /Today's 2048 Sprint was deleted/);
    assert.deepEqual(await store.startWord(), {gameId: "game1"});
    store.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await startSprint(store), sprint.startGame.reply);
  });

  it("is refused once it ended, its card is deleted or the chat is blocked", async () => {
    const store = await startedSprint({members: ["ann", "ben"], chat: {isGroup: false}});
    await store.join("ann");
    store.state.blocks = {ben: ["ann"]};
    await refused(send(store, "ann"), "unavailable");
    store.state.blocks = {};
    store.state.game!.status = "finished";
    await refused(send(store, "ann"), "ended");
    store.state.card!.deleted = true;
    await refused(send(store, "ann"), "deleted");
  });

  it("announces the winners when the last one has played or the day is over", async () => {
    const store = await startedSprint({members: ["ann", "ben"], chat: {title: undefined}});
    for (const uid of ["ann", "ben"]) {
      await store.join(uid);
      await send(store, uid);
    }
    const ending = {kind: "sprint2048", chatId: "chat1", gameId: "game1", title: "2048 Sprint", score};
    assert.deepEqual(store.state.announced, [{...ending, recipients: ["ann"], winners: ["ann", "ben"]}]);

    const late = await startedSprint({chat: {title: undefined}});
    await late.join("ann");
    await send(late, "ann");
    late.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await finishDueGame("chat1", "game1", late.deps), {...ending, recipients: ["ann"], winners: ["ann"]});
  });
});

describe("Mini Sudoku", () => {
  const sudoku = contract.sudokuMini;
  const {puzzle, solution} = sudoku.newResults;
  const solved = {board: solution, mistakes: 0, hints: 0};
  /** Leads to the seed of the example. */
  const random = () => (20261225 + 0.5) / 2 ** 32;
  const startSudoku = (store: ReturnType<typeof fakeStore>, uid = "ann") => (
    handleStartGame(as(uid, {kind: "sudokuMini"}), {...store.deps, random})
  );
  const startedSudoku = async (options: Parameters<typeof fakeStore>[0] = {}) => {
    const store = fakeStore(options);
    await startSudoku(store);
    return store;
  };
  const send = (store: ReturnType<typeof fakeStore>, uid: string, data: Data = solved) => (
    handleSubmitGame(as(uid, data), store.deps)
  );

  it("goes from the puzzle to the result, in the agreed shapes", async () => {
    const store = fakeStore({members: ["ann", "ben"], bankSizes: {easy: 0, medium: 0, hard: 0}});
    assert.deepEqual(await handleStartGame({auth: {uid: "ann"}, data: sudoku.startGame.request}, {...store.deps, random}), sudoku.startGame.reply);
    assert.deepEqual(store.state.results, sudoku.newResults);
    assert.deepEqual(await store.join("ann"), sudoku.joinGame.replyBeforePlaying);
    assert.deepEqual(store.state.secrets, {puzzle, solution, startedAt: sudoku.secrets.startedAt});
    store.state.now += 95_900;
    assert.deepEqual(await handleSubmitGame({auth: {uid: "ann"}, data: sudoku.submitGame.request}, store.deps), sudoku.submitGame.reply);
    // Ben gets the same puzzle with his own time, and nothing of how Ann did.
    assert.deepEqual(await store.join("ben"), sudoku.joinGame.replyBeforePlaying);
    store.state.now += 140_000;
    await send(store, "ben");
    assert.deepEqual(store.state.results, sudoku.results);
    assert.deepEqual(await store.join("ann"), sudoku.joinGame.replyAfterPlaying);
  });

  it("measures the time itself, from the first call on", async () => {
    const store = await startedSudoku();
    await store.join("ann");
    store.state.now += 30_000;
    assert.deepEqual(await store.join("ann"), {puzzle, seconds: 30});
    store.state.now += 15_000;
    const {result} = await send(store, "ann", {...solved, seconds: 1});
    assert.deepEqual("seconds" in result && result.seconds, {ann: 45});
    // A second try changes nothing.
    store.state.now += 15_000;
    assert.deepEqual(await send(store, "ann", {...solved, mistakes: 3}), {result});
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });

  it("refuses a board that isn't the solution, and keeps the place for another try", async () => {
    const store = await startedSudoku();
    await refused(send(store, "ann"), "notJoined");
    await store.join("ann");
    const swapped = solution.replaceAll("1", "x").replaceAll("2", "1").replaceAll("x", "2");
    for (const wrong of [
      {board: undefined}, {board: puzzle}, {board: swapped}, {board: [...solution]},
      {mistakes: undefined}, {mistakes: -1}, {mistakes: 0.5}, {hints: "0"}, {hints: 23},
    ]) {
      await rejectsWith(send(store, "ann", {...solved, ...wrong}), "invalid-argument");
    }
    await rejectsWith(store.guess("ann", "apple", 0), "invalid-argument");
    assert.deepEqual(store.state.game?.playedIds, []);
    await send(store, "ann");
    assert.deepEqual(store.state.game?.playedIds, ["ann"]);
  });

  it("gives a chat one game a day, apart from the other games", async () => {
    const store = await startedSudoku({members: ["ann", "ben"]});
    assert.deepEqual(store.state.latest, {sudokuMini: {day: "2026-01-01", gameId: "game1"}});
    assert.deepEqual(await startSudoku(store, "ben"), sudoku.startGame.replyWhenStarted);
    await store.join("ann");
    await send(store, "ann");
    assert.deepEqual(await startSudoku(store, "ann"), sudoku.startGame.replyWhenPlayed);
    store.state.card!.deleted = true;
    await assert.rejects(startSudoku(store), /Today's Mini Sudoku was deleted/);
    assert.deepEqual(await store.startWord(), {gameId: "game1"});
    store.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await startSudoku(store), sudoku.startGame.reply);
  });

  it("is refused once it ended, its card is deleted or the chat is blocked", async () => {
    const store = await startedSudoku({members: ["ann", "ben"], chat: {isGroup: false}});
    await store.join("ann");
    store.state.blocks = {ben: ["ann"]};
    await refused(send(store, "ann"), "unavailable");
    store.state.blocks = {};
    store.state.game!.status = "finished";
    await refused(send(store, "ann"), "ended");
    store.state.card!.deleted = true;
    await refused(send(store, "ann"), "deleted");
  });

  it("announces the fastest when the last one has played or the day is over", async () => {
    const store = await startedSudoku({members: ["ann", "ben"], chat: {title: undefined}});
    await store.join("ann");
    await store.join("ben");
    store.state.now += 60_000;
    await send(store, "ann", {...solved, mistakes: 1});
    store.state.now += 5_000;
    // Later, but without the 10 seconds for a wrong digit.
    await send(store, "ben");
    const ending = {kind: "sudokuMini", chatId: "chat1", gameId: "game1", title: "Mini Sudoku"};
    assert.deepEqual(store.state.announced, [{...ending, recipients: ["ann"], winners: ["ben"], score: 65}]);

    const late = await startedSudoku({chat: {title: undefined}});
    await late.join("ann");
    await send(late, "ann");
    late.state.now += GAME_LENGTH_MS;
    assert.deepEqual(await finishDueGame("chat1", "game1", late.deps), {...ending, recipients: ["ann"], winners: ["ann"], score: 0});

    const nobody = await startedSudoku();
    await nobody.join("ann");
    nobody.state.now += GAME_LENGTH_MS;
    assert.equal(await finishDueGame("chat1", "game1", nobody.deps), undefined);
  });
});

describe("Word Fuse", () => {
  const bombOf = (store: ReturnType<typeof fakeStore>) => store.state.game!.bomb as Bomb;
  const startBomb = (store: ReturnType<typeof fakeStore>, uid = "ann") => handleStartGame(as(uid, {kind: "wordBomb"}), store.deps);
  const act = (store: ReturnType<typeof fakeStore>, uid: string, action: string, data: Data = {}) => (
    handlePlayWordBomb(as(uid, {action, ...data}), store.deps)
  );
  /** Everyone here has it open and the first round is on. */
  const playing = async (options: Parameters<typeof fakeStore>[0] = {}, people = ["ann", "ben"]) => {
    const store = fakeStore(options);
    await startBomb(store);
    for (const uid of people) {
      await act(store, uid, "join");
    }
    await act(store, "ann", "start");
    return store;
  };

  it("starts with an empty circle", async () => {
    const store = fakeStore();
    assert.deepEqual(await startBomb(store), {gameId: "game1"});
    assert.deepEqual(bombOf(store), {...contract.wordBomb.newGame.bomb, activeAt: START});
    assert.equal(store.state.latest.wordBomb?.gameId, "game1");
    await refused(startBomb(fakeStore({members: ["ann"]})), "nobodyToPlay");
  });

  it("gives the game that is being played, and later a new one", async () => {
    const store = await playing();
    assert.deepEqual(await startBomb(store, "cat"), {gameId: "game1", already: "started"});
    store.state.now += LIVE_MS;
    assert.deepEqual(await startBomb(store, "cat"), {gameId: "game1"});
    assert.equal(bombOf(store).round, 0);
    store.state.card!.deleted = true;
    assert.deepEqual(await startBomb(store, "cat"), {gameId: "game1"});
  });

  it("needs two people who have it open", async () => {
    const store = fakeStore();
    await startBomb(store);
    await refused(act(store, "ann", "start"), "notJoined");
    await act(store, "ann", "join");
    await refused(act(store, "ann", "start"), "needsPlayers");
    await act(store, "ben", "join");
    await act(store, "ben", "leave");
    await refused(act(store, "ann", "start"), "needsPlayers");
    // Before the first round it stays open for a day.
    assert.equal(store.state.game!.finishBy, START + GAME_LENGTH_MS);
  });

  it("lets only the host start the first round", async () => {
    const store = fakeStore();
    const lobby = (uid: string) => act(store, uid, "join", {lobby: true});
    await startBomb(store);
    await lobby("ben");
    assert.equal(bombOf(store).host, "ben");
    await lobby("ann");
    await act(store, "ben", "leave");
    await lobby("ben");
    assert.deepEqual(bombOf(store), contract.wordBomb.inTheLobby);
    await refused(act(store, "ben", "start"), "notHost");
    await act(store, "ann", "leave");
    assert.deepEqual([bombOf(store).host, bombOf(store).circle], ["ben", ["ben"]]);
    await refused(act(store, "ben", "start"), "needsPlayers");
    await lobby("cat");
    await act(store, "ben", "start");
    assert.deepEqual([bombOf(store).round, "host" in bombOf(store), "seen" in bombOf(store)], [1, false, false]);
    // From now on it changes nothing, as before.
    const before = bombOf(store);
    await lobby("cat");
    assert.deepEqual(bombOf(store), before);
  });

  it("doesn't wait for a host whose app is gone, or for one with an older app", async () => {
    const store = fakeStore();
    const lobby = (uid: string) => act(store, uid, "join", {lobby: true});
    await startBomb(store);
    await lobby("ann");
    await lobby("ben");
    store.state.now += LOBBY_MS;
    await lobby("cat");
    assert.deepEqual([bombOf(store).host, bombOf(store).circle], ["cat", ["cat"]]);
    await lobby("ann");
    assert.deepEqual([bombOf(store).host, bombOf(store).circle], ["ann", ["cat", "ann"]]);

    const old = fakeStore();
    await startBomb(old);
    await act(old, "ann", "join");
    await act(old, "ben", "join");
    assert.equal(bombOf(old).host, null);
    await act(old, "ben", "start");
    assert.equal(bombOf(old).round, 1);
  });

  it("plays a word and a boom, and late people wait for the next round", async () => {
    const store = await playing();
    assert.deepEqual(store.state.game!.playedIds, ["ann", "ben"]);
    const {turn, turnUid, combo} = bombOf(store);
    assert.deepEqual(await act(store, "cat", "join"), {now: START});
    assert.deepEqual([bombOf(store).circle, bombOf(store).players.includes("cat")], [["ann", "ben", "cat"], false]);
    assert.deepEqual(await act(store, turnUid!, "word", {turn, word: "zzzz"}), {now: START, problem: "missesCombo"});
    const word = Object.entries({er: "winter", po: "pony", ha: "hand", in: "bring"}).find(([letters]) => letters === combo)?.[1];
    assert.ok(word, `No word for ${combo}`);
    assert.deepEqual(await act(store, turnUid!, "word", {turn, word: word.toUpperCase()}), {now: START});
    assert.deepEqual(bombOf(store).usedWords, [word]);
    // Sent twice.
    assert.deepEqual(await act(store, turnUid!, "word", {turn, word}), {now: START, problem: "tooLate"});

    const second = bombOf(store);
    await act(store, "cat", "boom", {turn: second.turn});
    assert.deepEqual(bombOf(store), second);
    store.state.now = second.endsAt + GRACE_MS;
    await Promise.all(["ann", "cat"].map((uid) => act(store, uid, "boom", {turn: second.turn})));
    assert.equal(bombOf(store).lives[second.turnUid!], 2);
    assert.equal(bombOf(store).turn, second.turn + 1);
    assert.equal(store.state.game!.finishBy, store.state.now + IDLE_MS);
    // Tapped while the round goes on.
    await act(store, "ann", "start");
    assert.equal(bombOf(store).round, 1);
  });

  it("refuses what the other games refuse", async () => {
    const store = await playing();
    await rejectsWith(act(store, "eve", "join"), "permission-denied");
    await rejectsWith(act(store, "ann", "win"), "invalid-argument");
    await rejectsWith(act(store, "ann", "word", {turn: 1}), "invalid-argument");
    await rejectsWith(act(store, "ann", "boom"), "invalid-argument");
    await rejectsWith(store.join("ann"), "invalid-argument");
    await rejectsWith(store.submit("ann"), "invalid-argument");
    store.state.blocks = {ann: ["ben"]};
    store.state.chat = {...store.state.chat, isGroup: false, memberIds: ["ann", "ben"]};
    await refused(act(store, "ben", "join"), "unavailable");
    store.state.game!.status = "finished";
    await refused(act(store, "ann", "boom", {turn: 1}), "ended");
    store.state.card!.deleted = true;
    await refused(act(store, "ann", "leave"), "deleted");
    const trivia = fakeStore();
    await trivia.start();
    await rejectsWith(act(trivia, "ann", "join"), "invalid-argument");
  });

  it("is full with 16 people", async () => {
    const people = Array.from({length: 16}, (_, index) => `p${index}`);
    const store = fakeStore({members: ["ann", ...people]});
    await startBomb(store);
    store.state.game!.playerIds = people;
    await refused(act(store, "ann", "join"), "full");
    await act(store, "p3", "join");
  });

  it("ends without telling anyone", async () => {
    const store = await playing();
    store.state.now += IDLE_MS;
    assert.equal(await finishDueGame("chat1", "game1", store.deps), undefined);
    assert.equal(store.state.game!.status, "finished");
  });
});
