import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {HttpsError} from "firebase-functions/https";
import {finishDueGame, GAME_TEXTS, handleStartGame, type GameEnding} from "../src/games";
import {
  DRAW_MS,
  drawCardText,
  drawResultText,
  drawWinnersOf,
  guessPoints,
  IDLE_MS,
  isRightGuess,
  LATE_GUESS_MS,
  LEAD_MS,
  MIN_ROUNDS,
  NEW_LIVE,
  nextDrawer,
  REVEAL_MS,
  WATCHING_MS,
  type LiveState,
} from "../src/quickDraw";
import {handlePlayQuickDraw, type QuickDrawTransaction} from "../src/quickDrawGame";
import {WORD_PACKS, wordsOf} from "../src/quickDrawWords";

type Data = Record<string, unknown>;
const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8")).quickDraw;
const START = Date.parse("2026-01-01T12:00:00Z");

/** Like Firestore, a transaction that throws writes nothing, and reads after writes fail. */
function table({members = ["ann", "ben", "cat"], isGroup = true}: {members?: string[]; isGroup?: boolean} = {}) {
  const state = {
    now: START,
    chat: {isGroup, title: "Family", memberIds: members} as Data,
    blocks: {} as Record<string, string[]>,
    deleted: [] as string[],
    card: undefined as Data | undefined,
    playerIds: [] as string[],
    playedIds: [] as string[],
    status: "open",
    finishBy: 0,
    live: NEW_LIVE as LiveState,
    results: {} as Data,
    secrets: {} as {word?: string; drewIn?: Record<string, number>; pack?: string},
    latest: undefined as {day: string; gameId: string} | undefined,
    words: [] as string[],
    watching: {} as Record<string, number>,
    guesses: [] as Array<{round: number; uid: string; text: string}>,
    announced: [] as GameEnding[],
    cleanUps: [] as Array<number | undefined>,
    gameCount: 0,
  };
  const deps = {
    now: () => new Date(state.now),
    random: Math.random,
    announce: async (ending: GameEnding) => { state.announced.push(ending); },
    cleanUp: async (_chat: string, _game: string, beforeRound?: number) => { state.cleanUps.push(beforeRound); },
    runTransaction: async <T>(fn: (tx: QuickDrawTransaction) => Promise<T>): Promise<T> => {
      const writes: Array<() => void> = [];
      const read = async <V>(value: V): Promise<V> => {
        assert.equal(writes.length, 0, "read after write");
        return structuredClone(value);
      };
      const later = (change: () => void) => { writes.push(change); };
      const tx = {
        getChat: () => read(state.chat),
        deletedAmong: (uids: string[]) => read(uids.filter((uid) => state.deleted.includes(uid))),
        getBlocked: (uid: string) => read(state.blocks[uid] ?? []),
        getCard: () => read(state.card),
        getGame: async () => {
          await read(undefined);
          const {live, finishBy, playerIds, playedIds, status} = state;
          const {endsAt, ...rest} = live;
          return state.card && {
            kind: "quickDraw", status, playerIds, playedIds,
            live: {...rest, ...(endsAt ? {endsAt: {toMillis: () => endsAt}} : {})},
            finishBy: {toMillis: () => finishBy},
          };
        },
        getResults: () => read(state.results),
        getSecrets: () => read(state.secrets),
        getStartCount: () => read(undefined),
        getLatest: () => read(state.latest),
        createGame: ({finishBy, starterUid, pack}: {finishBy: Date; starterUid: string; pack: string}) => {
          later(() => {
            state.gameCount += 1;
            Object.assign(state, {
              card: {senderId: starterUid}, finishBy: finishBy.getTime(), live: NEW_LIVE, status: "open",
              playerIds: [], playedIds: [], results: {scores: {}, rounds: 0}, secrets: {pack, drewIn: {}}, watching: {},
            });
          });
          return `game${state.gameCount + 1}`;
        },
        setLatest: (_: string, _kind: string, latest: {day: string; gameId: string}) => later(() => { state.latest = latest; }),
        setStartCount: () => later(() => undefined),
        addPlayer: (_: string, _game: string, uid: string) => later(() => { state.playerIds = [...state.playerIds, uid]; }),
        finishGame: () => later(() => { state.status = "finished"; }),
        getWatching: () => read(state.watching),
        getDrawnWords: () => read(state.words),
        setDrawnWords: (_: string, words: string[]) => later(() => { state.words = words; }),
        setWatching: (_: string, _game: string, uid: string) => later(() => { state.watching[uid] = state.now; }),
        stopWatching: (_: string, _game: string, uid: string) => later(() => { delete state.watching[uid]; }),
        saveDraw: (_: string, _game: string, {live, finishBy, playedIds, secrets}: Parameters<QuickDrawTransaction["saveDraw"]>[2]) => later(() => {
          state.live = live;
          state.finishBy = finishBy?.getTime() ?? state.finishBy;
          state.playedIds = playedIds ?? state.playedIds;
          state.secrets = {...state.secrets, ...secrets};
          state.results = {scores: live.scores, rounds: live.round};
        }),
        addDrawGuess: (_: string, _game: string, guess: {round: number; uid: string; text: string}) => later(() => { state.guesses.push(guess); }),
      } as unknown as QuickDrawTransaction;
      const result = await fn(tx);
      writes.forEach((write) => write());
      return result;
    },
  };
  const play = (uid: string, data: Data) => handlePlayQuickDraw({auth: {uid}, data: {chatId: "chat1", gameId: "game1", ...data}}, deps);
  const start = (uid = "ann") => handleStartGame({auth: {uid}, data: {chatId: "chat1", kind: "quickDraw"}}, deps);
  const join = (uid: string) => play(uid, {action: "join"});
  const next = (uid: string) => play(uid, {action: "next"});
  const guess = (uid: string, text: string, round = state.live.round) => play(uid, {action: "guess", round, guess: text});
  /** Lets the phase run out while these people keep watching, and goes on. */
  const passTime = async (...uids: string[]) => {
    state.now = (state.live.endsAt ?? state.now) + 1;
    uids.forEach((uid) => { state.watching[uid] = state.now; });
    return next(uids[0]);
  };
  /** What an app that has the lobby asks for. */
  const lobby = (uid: string, action: "join" | "next" | "start") => play(uid, {action, lobby: true});
  const leave = (uid: string) => play(uid, {action: "leave"});
  return {state, deps, start, join, next, guess, passTime, lobby, leave};
}

async function begun(...uids: string[]) {
  const game = table();
  await game.start();
  for (const uid of uids) {
    await game.join(uid);
  }
  return game;
}

const refused = (promise: Promise<unknown>, expected: string) => assert.rejects(promise, (error: unknown) => (
  error instanceof HttpsError && ((error.details as {reason?: string})?.reason ?? error.code) === expected
));

describe("the words of Doodle Guess", () => {
  it("has plenty, each once, short enough and in plain letters", () => {
    for (const {words} of Object.values(WORD_PACKS)) {
      assert.ok(words.length >= 250, String(words.length));
      assert.equal(new Set(words).size, words.length);
      for (const word of words) {
        assert.match(word, /^[a-z]+( [a-z]+){0,2}$/);
        assert.ok(word.length <= 20, word);
      }
    }
    assert.deepEqual(wordsOf("gone"), wordsOf("default"));
  });

  it("takes a guess with other capitals, spaces, punctuation or an s", () => {
    for (const guess of ["hot dog", "Hotdog", " HOT-DOG! ", "hot dogs"]) {
      assert.ok(isRightGuess(guess, "hot dog"), guess);
    }
    assert.ok(isRightGuess("grape", "grapes"));
    for (const guess of ["hot", "dog", "", "s", "!"]) {
      assert.ok(!isRightGuess(guess, "hot dog"), guess);
    }
  });
});

describe("the points and turns of Doodle Guess", () => {
  it("counts speed for both and a streak for the guesser", () => {
    assert.deepEqual(guessPoints(DRAW_MS, 0), {guesser: 100, drawer: 50});
    assert.deepEqual(guessPoints(DRAW_MS + LEAD_MS, 0), {guesser: 100, drawer: 50});
    assert.deepEqual(guessPoints(0, 0), {guesser: 50, drawer: 0});
    assert.deepEqual(guessPoints(-500, 2), {guesser: 70, drawer: 0});
    assert.deepEqual(guessPoints(DRAW_MS / 2, 99), {guesser: 125, drawer: 25});
  });

  it("lets everyone draw who is there, newcomers soon", () => {
    assert.equal(nextDrawer(["ann", "ben", "cat"], ["ann", "ben", "cat"], {}), "ann");
    assert.equal(nextDrawer(["ann", "ben", "cat"], ["ann", "ben", "cat"], {ann: 3, ben: 1, cat: 2}), "ben");
    assert.equal(nextDrawer(["ann", "ben", "cat"], ["ann", "cat"], {ann: 3, ben: 1, cat: 2}), "cat");
    assert.equal(nextDrawer(["ann", "ben", "new"], ["ann", "ben", "new"], {ann: 1, ben: 2}), "new");
  });

  it("uses the exact words", () => {
    const {one, two, none} = contract.resultTexts;
    assert.equal(drawResultText(["Ann"], 620), one);
    assert.equal(drawResultText(["Ann", "Ben"], 620), two);
    assert.equal(drawResultText([], 0), none);
    assert.equal(drawCardText("Ann"), contract.card.text);
    assert.equal(GAME_TEXTS.quickDraw.name, contract.chatPreview);
    assert.deepEqual(drawWinnersOf(["ann", "ben"], {ann: 0}), []);
    assert.deepEqual(drawWinnersOf(["ann", "ben", "cat"], {ann: 5, cat: 5}), ["ann", "cat"]);
  });
});

describe("the lobby of Doodle Guess", () => {
  it("fills up until the host starts the game", async () => {
    const {state, start, lobby} = table();
    await start();
    await lobby("ann", "join");
    await refused(lobby("ann", "start"), "needsPlayers");
    await lobby("ben", "join");
    assert.deepEqual(state.live, contract.lobbyGame.live);
    await lobby("cat", "join");
    await lobby("ben", "next");
    assert.deepEqual([state.live.round, state.live.lobby?.here], [0, ["ann", "ben", "cat"]]);
    assert.equal(state.finishBy, START + 24 * 60 * 60 * 1000);
    await refused(lobby("ben", "start"), "notHost");
    assert.equal((await lobby("ann", "start")).word, state.secrets.word);
    assert.deepEqual([state.live.phase, state.live.round, state.live.lobby], ["drawing", 1, undefined]);
    assert.deepEqual(state.playedIds, ["ann", "ben", "cat"]);
    // Tapped twice.
    await lobby("ann", "start");
    assert.equal(state.live.round, 1);
  });

  it("makes the next one the host when the host leaves, and gives it back", async () => {
    const {state, start, lobby, leave} = table();
    await start();
    for (const uid of ["ann", "ben", "cat"]) {
      await lobby(uid, "join");
    }
    await leave("ann");
    assert.deepEqual(state.live.lobby, {host: "ben", here: ["ben", "cat"], hosts: ["ben", "cat"]});
    await lobby("ann", "join");
    assert.equal(state.live.lobby?.host, "ann");
    // Ann's and Ben's phones ran out of power.
    state.now += WATCHING_MS;
    state.watching.cat = state.now;
    await lobby("cat", "next");
    assert.deepEqual(state.live.lobby, {host: "cat", here: ["cat"], hosts: ["cat"]});
    await lobby("ben", "join");
    await lobby("cat", "start");
    assert.equal(state.live.round, 1);
  });

  it("makes whoever came first the host while the starter isn't there", async () => {
    const {state, start, lobby, leave} = table();
    await start("cat");
    await lobby("ben", "join");
    await lobby("ann", "join");
    assert.equal(state.live.lobby?.host, "ben");
    await lobby("cat", "join");
    assert.equal(state.live.lobby?.host, "cat");
    await leave("cat");
    await leave("ben");
    await leave("ann");
    assert.deepEqual(state.live.lobby, {host: null, here: [], hosts: []});
    await refused(leave("eve"), "permission-denied");
  });

  it("still begins by itself when nobody's app has the button", async () => {
    const {state, start, join, next, lobby, leave} = table();
    await start();
    await join("ann");
    await lobby("ben", "join");
    await join("cat");
    // Ann's app is an older one.
    assert.deepEqual([state.live.round, state.live.lobby?.host], [0, "ben"]);
    await next("ann");
    assert.equal(state.live.round, 0);
    await leave("ben");
    assert.deepEqual([state.live.round, state.live.lobby?.host], [0, null]);
    await next("ann");
    assert.equal(state.live.round, 1);
  });

  it("has no lobby after the first round", async () => {
    const {state, lobby, leave, passTime} = await begun("ann", "ben");
    await leave("ben");
    assert.deepEqual([state.live.phase, Object.keys(state.watching)], ["drawing", ["ann"]]);
    await passTime("ann");
    await passTime("ann");
    assert.equal(state.live.phase, "waiting");
    await lobby("ben", "join");
    assert.deepEqual([state.live.round, state.live.phase], [2, "drawing"]);
  });
});

describe("playing Doodle Guess", () => {
  it("waits for a second person, then gives only the drawer the word", async () => {
    const {state, start, join} = table();
    assert.deepEqual(await start(), contract.startGame.reply);
    assert.deepEqual(await join("ann"), {now: START, round: 0});
    assert.equal(state.live.phase, "waiting");
    assert.deepEqual(await join("ben"), {now: START, round: 1});
    const {phase, drawerId, endsAt, rounds, lengths} = state.live;
    assert.deepEqual({phase, drawerId, endsAt, rounds}, {phase: "drawing", drawerId: "ann", endsAt: START + LEAD_MS + DRAW_MS, rounds: MIN_ROUNDS});
    const word = state.secrets.word!;
    assert.deepEqual(lengths, word.split(" ").map((part) => part.length));
    assert.ok(!JSON.stringify(state.live).includes(word));
    assert.deepEqual(await join("ann"), {now: START, round: 1, word});
    assert.deepEqual(state.playedIds, ["ann", "ben"]);
    assert.equal(state.finishBy, START + IDLE_MS);
  });

  it("ends the round with the first right guess, and shows wrong ones", async () => {
    const {state, guess} = await begun("ann", "ben", "cat");
    const word = state.secrets.word!;
    assert.deepEqual(await guess("ben", "  my   guess "), {now: START, round: 1, correct: false});
    assert.deepEqual(state.guesses, [{round: 1, uid: "ben", text: "my guess"}]);
    state.now += LEAD_MS + DRAW_MS / 2;
    assert.equal((await guess("cat", word.toUpperCase())).correct, true);
    assert.deepEqual(state.live.points, {cat: 75, ann: 25});
    assert.deepEqual(state.live.scores, {cat: 75, ann: 25});
    assert.deepEqual([state.live.phase, state.live.word, state.live.winnerId], ["reveal", word, "cat"]);
    // A moment later is too late, and not an error.
    assert.deepEqual(await guess("ben", word), {now: state.now, round: 1});
    assert.deepEqual(state.live.scores, {cat: 75, ann: 25});
  });

  it("goes on only when the time is up, once however many ask", async () => {
    const {state, next, passTime} = await begun("ann", "ben");
    const word = state.secrets.word;
    await next("ben");
    assert.equal(state.live.phase, "drawing");
    await passTime("ben", "ann");
    assert.deepEqual([state.live.phase, state.live.word, state.live.winnerId], ["reveal", word, undefined]);
    assert.equal(state.live.endsAt, state.now + REVEAL_MS);
    await next("ann");
    assert.equal(state.live.phase, "reveal");
    const reply = await passTime("ben", "ann");
    assert.deepEqual([state.live.phase, state.live.round, state.live.drawerId], ["drawing", 2, "ben"]);
    assert.equal(reply.word, state.secrets.word);
    assert.equal(state.live.word, undefined);
    assert.equal((await next("ann")).word, undefined);
    assert.equal(state.live.round, 2);
    assert.deepEqual(state.cleanUps, [2]);
    assert.notEqual(state.words[0], state.words[1]);
  });

  it("lets someone in mid-round, who can guess at once and draws next", async () => {
    const {state, join, guess, passTime} = await begun("ann", "ben");
    assert.deepEqual(await join("cat"), {now: START, round: 1});
    assert.equal(state.live.drawerId, "ann");
    assert.equal((await guess("cat", state.secrets.word!)).correct, true);
    assert.deepEqual(state.playedIds, ["ann", "ben", "cat"]);
    await passTime("ann", "ben", "cat");
    // Ben was there first, and hasn't drawn either.
    assert.equal(state.live.drawerId, "ben");
    await passTime("ann", "ben", "cat");
    await passTime("ann", "ben", "cat");
    assert.equal(state.live.drawerId, "cat");
  });

  it("keeps a streak over one's own drawing, and ends it when someone else guesses", async () => {
    const {state, guess, passTime} = await begun("ann", "ben");
    await guess("ben", state.secrets.word!);
    assert.deepEqual(state.live.streaks, {ben: 1});
    await passTime("ann", "ben");
    await guess("ann", state.secrets.word!);
    assert.deepEqual(state.live.streaks, {ben: 1, ann: 1});
    await passTime("ann", "ben");
    await guess("ben", state.secrets.word!);
    assert.equal(state.live.points?.ben, 110);
    assert.deepEqual(state.live.streaks, {ann: 1, ben: 2});
    await passTime("ann", "ben");
    await passTime("ann", "ben");
    // Nobody guessed Ben's drawing.
    assert.deepEqual(state.live.streaks, {ben: 2});
  });

  it("skips people who left, pauses for one alone, and goes on when someone is back", async () => {
    const {state, join, passTime} = await begun("ann", "ben", "cat");
    await passTime("ann", "cat");
    state.watching.ben = state.now - WATCHING_MS;
    await passTime("ann", "cat");
    assert.equal(state.live.drawerId, "cat");
    await passTime("ann");
    state.watching = {};
    await passTime("ann");
    assert.deepEqual([state.live.phase, state.live.round], ["waiting", 2]);
    assert.equal(state.live.drawerId, undefined);
    state.watching = {ann: state.now};
    await join("ben");
    assert.deepEqual([state.live.phase, state.live.round, state.live.drawerId], ["drawing", 3, "ben"]);
  });

  it("ends after the last round, and tells those who aren't watching", async () => {
    const {state, join, guess, passTime} = await begun("ann", "ben", "cat");
    await guess("cat", state.secrets.word!);
    while (state.status === "open") {
      await passTime("ann", "ben");
      state.watching.cat = 0;
    }
    assert.equal(state.live.round, MIN_ROUNDS);
    assert.deepEqual(state.announced, [{
      kind: "quickDraw", chatId: "chat1", gameId: "game1", title: "Family", recipients: ["cat"], winners: ["cat"], score: 100,
    }]);
    assert.equal(state.cleanUps.at(-1), undefined);
    assert.deepEqual(state.results, {scores: {cat: 100, ann: 50}, rounds: MIN_ROUNDS});
    await refused(join("ann"), "ended");
  });

  it("gives everyone in a big chat a turn", async () => {
    const people = Array.from({length: 14}, (_, index) => `p${index}`);
    const {state, start, join, passTime} = table({members: people});
    await start("p0");
    for (const uid of people) {
      await join(uid);
    }
    const drawers = new Set<string>();
    while (state.status === "open") {
      drawers.add(state.live.drawerId ?? "");
      await passTime(...people);
      if (state.live.phase === "drawing") {
        assert.equal(state.live.rounds, 14);
      }
    }
    assert.equal(drawers.size, 14);
  });

  it("refuses what isn't allowed", async () => {
    const {state, start, join, next, guess} = await begun("ann", "ben");
    await refused(guess("ann", state.secrets.word!), "invalid-argument");
    await refused(guess("cat", "house"), "notJoined");
    await refused(next("cat"), "notJoined");
    await refused(join("dan"), "permission-denied");
    await refused(guess("ben", "   "), "invalid-argument");
    await refused(guess("ben", "x".repeat(41)), "invalid-argument");
    // In time by the app, a little late here.
    state.now = state.live.endsAt! + LATE_GUESS_MS;
    assert.equal((await guess("ben", state.secrets.word!)).correct, true);
    // One game at a time, until it is over or its card is gone.
    assert.deepEqual(await start("cat"), contract.startGame.replyWhenStarted);
    state.card = {deleted: true};
    await refused(join("ben"), "deleted");
    assert.deepEqual(await start("cat"), {gameId: "game2"});
  });

  it("isn't played by two people who blocked each other", async () => {
    const {state, start, join} = table({members: ["ann", "ben"], isGroup: false});
    await start();
    await join("ann");
    state.blocks = {ben: ["ann"]};
    await refused(join("ben"), "unavailable");
  });

  it("ends by itself when everyone has left", async () => {
    const {state, deps, guess} = await begun("ann", "ben");
    await guess("ben", state.secrets.word!);
    assert.equal(await finishDueGame("chat1", "game1", deps), undefined);
    state.now += IDLE_MS;
    const ending = await finishDueGame("chat1", "game1", deps);
    assert.deepEqual([ending?.kind, ending?.winners, ending?.score], ["quickDraw", ["ben"], 100]);
    assert.equal(state.status, "finished");
  });
});
