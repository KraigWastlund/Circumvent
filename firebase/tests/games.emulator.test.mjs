// Runs the real game functions against the Firestore emulator, with sending replaced. See
// "npm run test:games" in the README. The emulator can hold a lock for up to 30 seconds, so
// tests where two calls meet get a generous time limit.
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {createRequire} from "node:module";
import {beforeEach, describe, it} from "node:test";

// Never let this reach a real project.
assert.ok(process.env.FIRESTORE_EMULATOR_HOST, "Run this through emulators:exec.");
assert.match(process.env.GCLOUD_PROJECT ?? "", /^demo-/, "Use a demo- project.");
process.env.MESSAGE_KEY = Buffer.alloc(32, 7).toString("base64");

const functionsRequire = createRequire(new URL("../functions/package.json", import.meta.url));
const functions = functionsRequire("./lib/index.js");
const {deleteIdentity, leaveChats, leaveGames} = functionsRequire("./lib/accountDeletion.js");
const {allowedMoves, GemGame} = functionsRequire("./lib/gemBlitz.js");
const {SprintGame} = functionsRequire("./lib/sprint2048.js");
const {wordsIn} = functionsRequire("./lib/wordHunt.js");
const {chatKey, isSealed, unseal} = functionsRequire("./lib/messageCrypto.js");
const {FieldValue, getFirestore, Timestamp} = functionsRequire("firebase-admin/firestore");
const contract = JSON.parse(readFileSync(new URL("gameContract.json", import.meta.url), "utf8"));
const db = getFirestore();

let sent = [];
let failSending = false;
functionsRequire("firebase-admin/messaging").getMessaging().sendEach = async (messages) => {
  if (failSending) {
    throw new Error("no push today");
  }
  sent.push(...messages);
  return {successCount: messages.length, failureCount: 0, responses: messages.map(() => ({success: true}))};
};

const RACE = {timeout: 120_000};
const DAY = 24 * 3_600_000;
const call = (name, uid, data) => functions[name].run({auth: {uid}, data: {chatId: "family", ...data}});
const start = async (uid = "ann", level = "easy") => (await call("startGame", uid, {kind: "trivia", level})).gameId;
const join = (uid, gameId) => call("joinGame", uid, {gameId});
const submit = (uid, gameId, answers = Array(10).fill(0)) => call("submitGame", uid, {gameId, answers});
const play = async (uid, gameId, answers) => {
  await join(uid, gameId);
  return (await submit(uid, gameId, answers)).result;
};
const startWord = async (uid = "ann") => (await call("startGame", uid, {kind: "wordGuess"})).gameId;
/** Makes the chat's latest game of Word Guess one of an earlier day. */
const dayPasses = () => db.doc("wordGuessHistory/family").update({"latest.day": "2026-01-01"});
const guess = (uid, gameId, word, turn) => call("guessWord", uid, {gameId, guess: word, turn});
/** Joins and makes these guesses. Returns the last reply. */
const guessAll = async (uid, gameId, words) => {
  await join(uid, gameId);
  let reply;
  for (const [turn, word] of words.entries()) {
    reply = await guess(uid, gameId, word, turn);
  }
  return reply;
};
/** Five words that aren't the secret one. */
const missesFor = (word) => ["crane", "paper", "light", "moody", "story", "think"].filter((miss) => miss !== word).slice(0, 5);
const startGems = async (uid = "ann") => (await call("startGame", uid, {kind: "gemBlitz"})).gameId;
/** Joins and makes the first allowed move, or the last one, 20 times. */
const playGems = async (uid, gameId, place = 0) => {
  const {seed} = await join(uid, gameId);
  const game = new GemGame(seed);
  const moves = Array.from({length: 20}, () => {
    const move = allowedMoves(game.board).at(place);
    game.play(move);
    return move;
  });
  return {moves, score: game.score, reply: await call("submitGame", uid, {gameId, moves, score: game.score})};
};
const runJob = () => functions.finishGames.run({scheduleTime: new Date().toISOString()});

const chat = db.doc("chats/family");
const card = (gameId) => chat.collection("messages").doc(gameId);
const game = (gameId) => chat.collection("games").doc(gameId);
const results = (gameId) => game(gameId).collection("results").doc("current");
const secrets = (gameId) => db.doc(`gameSecrets/family_${gameId}`);
const read = async (ref) => (await ref.get()).data();
const makeDue = (gameId) => game(gameId).update({finishBy: Timestamp.fromMillis(Date.now() - 1000)});
const deleteCard = (gameId) => card(gameId).update({deleted: true, text: FieldValue.delete()});
const setMembers = (memberIds, extra = {}) => chat.set({memberIds, isGroup: true, title: "Family", ...extra});
const reasonOf = (promise) => promise.then(() => "done", (error) => error.details?.reason ?? error.code);
const people = (count) => Array.from({length: count}, (_, index) => `p${index}`);
const deleteAccount = async (uid) => {
  await deleteIdentity(db, uid);
  await leaveChats(db, uid);
  await leaveGames(db, uid);
};

/** The same with every value replaced by its type, so documents can be compared with the examples. */
function shape(value) {
  if (Array.isArray(value)) return value.map(shape);
  if (value instanceof Timestamp || (typeof value === "string" && /^\d{4}-\d\d-\d\dT/.test(value))) return "time";
  if (Number.isInteger(value)) return "whole number";
  if (value === null || typeof value !== "object") return typeof value;
  return Object.fromEntries(Object.entries(value).map(([key, inner]) => [key, shape(inner)]));
}

/** Loads this many questions of each difficulty. Their text starts with the difficulty. */
async function setQuestions(counts) {
  const batch = db.batch();
  const lists = {};
  for (const [difficulty, count] of Object.entries(counts)) {
    lists[difficulty] = Array.from({length: count}, (_, index) => `${difficulty}-${index}`);
    lists[difficulty].forEach((id, index) => batch.set(db.doc(`triviaQuestions/${id}`), {
      text: `${difficulty} placeholder question ${index}`, choices: ["Choice A", "Choice B", "Choice C", "Choice D"], answer: index % 4,
    }));
  }
  batch.set(db.doc("config/trivia"), lists);
  await batch.commit();
}
const askedIn = async (gameId) => (await read(results(gameId))).questions.map(({text}) => text);
const difficultiesOf = (texts) => texts.map((text) => text.split(" ")[0]);

beforeEach(async () => {
  await fetch(
    `http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`,
    {method: "DELETE"},
  );
  sent = [];
  failSending = false;
  for (const uid of ["ann", "ben", "cat", "dan"]) {
    await db.doc(`users/${uid}`).set({fcmTokens: {d: `token-${uid}`}});
    await db.doc(`publicProfiles/${uid}`).set({displayName: uid[0].toUpperCase() + uid.slice(1)});
  }
  await setMembers(["ann", "ben", "cat"]);
  await setQuestions({easy: 30, medium: 30, hard: 30});
});

describe("a game", () => {
  it("runs from the card to the result, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await start();

    assert.deepEqual(shape(await read(card(gameId))), shape(contract.card));
    assert.deepEqual(await read(card(gameId)).then(({createdAt, ...rest}) => rest), {
      senderId: "ann", type: "text", text: "Ann started Trivia. Update Yak Yak to play.", game: {id: gameId, kind: "trivia", level: "easy"},
    });
    const {lastMessageText, lastMessageSenderId, lastMessageAt, updatedAt} = await read(chat);
    assert.deepEqual([lastMessageText, lastMessageSenderId], ["Trivia", "ann"]);
    assert.ok(lastMessageAt.isEqual(updatedAt));
    const {finishBy, createdAt, ...opened} = await read(game(gameId));
    assert.deepEqual(opened, {kind: "trivia", status: "open", playerIds: [], playedIds: []});
    assert.ok(Math.abs(finishBy.toMillis() - createdAt.toMillis() - DAY) < 60_000);
    assert.deepEqual(shape(await read(results(gameId))), shape(contract.newResults));

    const joined = await join("ann", gameId);
    assert.deepEqual(shape(joined), shape(contract.joinGame.replyBeforePlaying));
    assert.deepEqual(await join("ben", gameId), joined);
    const {questions} = await read(results(gameId));
    const right = questions.map(({answer}) => answer);
    const {result} = await submit("ann", gameId, right.map((answer, index) => (index < 8 ? answer : (answer + 1) % 4)));
    assert.equal(result.score, 8);
    assert.deepEqual(result.questions, questions);
    assert.deepEqual(shape(result), shape(contract.submitGame.reply.result));
    assert.deepEqual(shape(await read(game(gameId))), shape(contract.openGame));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(contract.secrets));

    const before = await read(chat);
    await play("ben", gameId, right.map((answer) => (answer + 1) % 4));
    assert.deepEqual(shape(await read(game(gameId))), shape(contract.finishedGame));
    assert.deepEqual(shape(await read(results(gameId))), shape(contract.results));
    assert.deepEqual((await read(results(gameId))).scores, {ann: 8, ben: 0});
    assert.deepEqual(shape(await join("ann", gameId)), shape(contract.joinGame.replyAfterPlaying));

    assert.equal(sent.length, 1);
    const [{token, notification, data, apns}] = sent;
    assert.deepEqual([token, notification], ["token-ann", {title: "Family", body: "Ann won Trivia with 8 out of 10"}]);
    assert.deepEqual(data, {type: "gameResult", chatId: "family"});
    assert.deepEqual(apns.payload.aps, {alert: notification, sound: "default"});
    // The result isn't a message: the chat list stays as it was.
    assert.deepEqual(await read(chat), before);
  });

  it("lets a whole chat of 16 play, and ends with the last of them", async () => {
    await setMembers(people(16));
    for (const uid of people(16)) {
      await db.doc(`users/${uid}`).set({fcmTokens: {d: `token-${uid}`}});
      await db.doc(`publicProfiles/${uid}`).set({displayName: uid.toUpperCase()});
    }
    const gameId = await start("p0");
    for (const uid of people(16)) {
      assert.equal((await play(uid, gameId)).finished, uid === "p15");
    }
    assert.deepEqual((await read(game(gameId))).playedIds, people(16));
    assert.deepEqual(Object.keys((await read(results(gameId))).scores).sort(), people(16).sort());
    assert.deepEqual(sent.map(({token}) => token).sort(), people(15).map((uid) => `token-${uid}`).sort());
    assert.match(sent[0].notification.body, /^P0, P1, .*P14 and P15 tied at Trivia with \d+ out of 10$/);
  });

  it("encrypts the card and the preview from the first write", async () => {
    await db.doc("config/messageEncryption").set({enabled: true});
    const gameId = await start();
    const key = chatKey(process.env.MESSAGE_KEY, "family");
    const {text, game: map} = await read(card(gameId));
    const {lastMessageText} = await read(chat);
    assert.ok(isSealed(text) && isSealed(lastMessageText));
    assert.equal(unseal(text, key), "Ann started Trivia. Update Yak Yak to play.");
    assert.equal(unseal(lastMessageText, key), "Trivia");
    assert.deepEqual(map, {id: gameId, kind: "trivia", level: "easy"});
  });

  it("tells every unmuted member but the starter that it started", async () => {
    await setMembers(["ann", "ben", "cat", "dan"], {mutedBy: {dan: true}});
    const gameId = await start("ann", "mixed");
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.deepEqual(sent.map(({token, notification}) => [token, notification.title, notification.body]).sort(), [
      ["token-ben", "Family", "Ann: Started a game of Mixed Trivia"],
      ["token-cat", "Family", "Ann: Started a game of Mixed Trivia"],
    ]);
  });

  it("writes nothing when it can't start", async () => {
    await setQuestions({easy: 9, medium: 30, hard: 2});
    for (const level of ["easy", "hard", "mixed"]) {
      assert.equal(await reasonOf(start("ann", level)), "notReady", level);
    }
    for (const level of [undefined, "expert"]) {
      assert.equal(await reasonOf(call("startGame", "ann", {kind: "trivia", level})), "invalid-argument");
    }
    await setMembers(["ann"]);
    assert.equal(await reasonOf(start()), "nobodyToPlay");
    assert.equal(await reasonOf(start("eve")), "permission-denied");
    for (const collection of ["gameSecrets", "triviaHistory", "gameRateLimits", "chats/family/messages", "chats/family/games"]) {
      assert.equal((await db.collection(collection).get()).size, 0, collection);
    }
  });

  it("starts a level that has enough questions when another one doesn't", async () => {
    await setQuestions({easy: 3, medium: 4, hard: 3});
    assert.equal(await reasonOf(start("ann", "medium")), "notReady");
    await start("ann", "mixed");
    await setQuestions({easy: 0, medium: 10, hard: 0});
    await start("ann", "medium");
  });

  it("asks only questions of its level, or 3 easy, 4 medium and 3 hard ones in that order", async () => {
    for (const level of ["easy", "medium", "hard"]) {
      assert.deepEqual(difficultiesOf(await askedIn(await start("ann", level))), Array(10).fill(level));
    }
    assert.deepEqual(difficultiesOf(await askedIn(await start("ann", "mixed"))), [
      "easy", "easy", "easy", "medium", "medium", "medium", "medium", "hard", "hard", "hard",
    ]);
  });

  it("repeats no question of a difficulty until the chat has had them all, whatever it plays in between", async () => {
    await setQuestions({easy: 20, medium: 20, hard: 20});
    const asked = [];
    for (const level of ["easy", "mixed", "hard", "medium", "mixed", "easy", "hard", "medium"]) {
      asked.push(...await askedIn(await start("ann", level)));
    }
    for (const difficulty of ["easy", "medium", "hard"]) {
      const ofIt = asked.filter((text) => text.startsWith(difficulty));
      assert.ok(ofIt.length > 20);
      assert.equal(new Set(ofIt.slice(0, 20)).size, 20, difficulty);
      // Then the ones it had longest ago.
      assert.deepEqual(ofIt.slice(20), ofIt.slice(0, ofIt.length - 20));
    }
  });

  it("changes only the history of the difficulties it uses", async () => {
    const history = db.doc("triviaHistory/family");
    await start("ann", "mixed");
    const before = await read(history);
    assert.deepEqual([before.easy.length, before.medium.length, before.hard.length], [3, 4, 3]);
    await start("ann", "easy");
    const after = await read(history);
    assert.equal(after.easy.length, 13);
    assert.deepEqual([after.medium, after.hard], [before.medium, before.hard]);
  });
});

describe("calls that meet", () => {
  it("gives the last place to one of two people", RACE, async () => {
    await setMembers(people(16));
    const gameId = await start("p0");
    for (const uid of people(15)) {
      await join(uid, gameId);
    }
    // p0 left and p16 came instead.
    await setMembers(people(17).slice(1));
    const outcomes = await Promise.all(["p15", "p16"].map((uid) => reasonOf(join(uid, gameId))));
    assert.deepEqual(outcomes.sort(), ["done", "full"]);
    assert.equal((await read(game(gameId))).playerIds.length, 16);
  });

  it("ends once when the last two people send answers together", RACE, async () => {
    const gameId = await start();
    await play("ann", gameId);
    await Promise.all(["ben", "cat"].map((uid) => join(uid, gameId)));
    const replies = await Promise.all(["ben", "cat"].map((uid) => submit(uid, gameId)));
    assert.deepEqual(replies.map(({result}) => result.finished).sort(), [false, true]);
    assert.equal((await read(game(gameId))).status, "finished");
    assert.deepEqual(Object.keys((await read(results(gameId))).scores).sort(), ["ann", "ben", "cat"]);
    assert.equal(sent.length, 2);
  });

  it("counts the same person's answers once", RACE, async () => {
    const gameId = await start();
    await join("ann", gameId);
    const [first, second] = await Promise.all([submit("ann", gameId, Array(10).fill(1)), submit("ann", gameId, Array(10).fill(2))]);
    assert.deepEqual(first, second);
    assert.deepEqual((await read(secrets(gameId))).picks.ann, first.result.picks);
    assert.deepEqual((await read(game(gameId))).playedIds, ["ann"]);
  });

  it("either counts an answer before the time is up or says the game has ended", RACE, async () => {
    const gameId = await start();
    await play("ann", gameId);
    await join("ben", gameId);
    await makeDue(gameId);
    const [outcome] = await Promise.all([reasonOf(submit("ben", gameId)), runJob(), runJob()]);
    const {status, playedIds} = await read(game(gameId));
    assert.equal(status, "finished");
    assert.ok(["done", "ended"].includes(outcome), outcome);
    assert.deepEqual(playedIds, outcome === "done" ? ["ann", "ben"] : ["ann"]);
    assert.deepEqual(sent.map(({token}) => token).sort(), playedIds.map((uid) => `token-${uid}`));
  });

  it("either counts an answer before the card is deleted or refuses it", RACE, async () => {
    const gameId = await start();
    await join("ann", gameId);
    const [outcome] = await Promise.all([reasonOf(submit("ann", gameId)), deleteCard(gameId)]);
    assert.ok(["done", "deleted"].includes(outcome), outcome);
    assert.deepEqual((await read(game(gameId))).playedIds, outcome === "done" ? ["ann"] : []);
    assert.equal(await reasonOf(join("ann", gameId)), "deleted");
    assert.equal(await reasonOf(submit("ann", gameId)), "deleted");
  });

  it("keeps every score when someone leaves during the last answers", RACE, async () => {
    const gameId = await start();
    await play("ann", gameId);
    await join("ben", gameId);
    await Promise.all([submit("ben", gameId), chat.update({memberIds: FieldValue.arrayRemove("cat")})]);
    const {status, playedIds} = await read(game(gameId));
    assert.deepEqual(playedIds, ["ann", "ben"]);
    if (status === "open") {
      await makeDue(gameId);
      await runJob();
    }
    assert.equal((await read(game(gameId))).status, "finished");
    assert.deepEqual(Object.keys((await read(results(gameId))).scores).sort(), ["ann", "ben"]);
  });

  it("leaves nothing of someone who deletes their account while joining or answering", RACE, async () => {
    for (const action of [join, submit]) {
      const gameId = await start();
      if (action === submit) {
        await join("ben", gameId);
      }
      await Promise.all([reasonOf(action("ben", gameId)), deleteAccount("ben")]);
      for (const ref of [game(gameId), results(gameId), secrets(gameId)]) {
        assert.doesNotMatch(JSON.stringify(await read(ref)), /"ben"/, ref.path);
      }
      await db.doc("deletedAccounts/ben").delete();
      await setMembers(["ann", "ben", "cat"]);
    }
  });
});

describe("Daily Word", () => {
  const word = contract.wordGuess;

  it("runs from the card to the result, in the agreed shapes", async () => {
    // Works without any Trivia questions.
    await db.doc("config/trivia").delete();
    await setMembers(["ann", "ben"]);
    const gameId = await startWord();
    assert.deepEqual(shape(await read(card(gameId))), shape(word.card));
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: word.card.text, game: {id: gameId, kind: "wordGuess"}});
    assert.equal((await read(chat)).lastMessageText, word.chatPreview);
    assert.deepEqual(shape(await read(results(gameId))), shape(word.newResults));
    const {word: secret} = await read(secrets(gameId));
    const {words, latest} = await read(db.doc("wordGuessHistory/family"));
    assert.deepEqual([words, latest.gameId], [[secret], gameId]);
    assert.match(latest.day, /^\d{4}-\d\d-\d\d$/);

    assert.deepEqual(await join("ann", gameId), word.joinGame.replyBeforeGuessing);
    assert.deepEqual(await join("ben", gameId), word.joinGame.replyBeforeGuessing);
    const [miss] = missesFor(secret);
    const first = await guess("ann", gameId, miss, 0);
    assert.deepEqual(shape(first), shape(word.guessWord.reply));
    assert.deepEqual(await join("ann", gameId), first);
    assert.deepEqual((await read(results(gameId))).patterns, {});
    const done = await guess("ann", gameId, secret, 1);
    assert.deepEqual(shape(done), shape(word.guessWord.lastReply));
    assert.equal(done.result.word, secret);
    assert.deepEqual(shape(await read(game(gameId))), shape(word.openGame));

    const before = await read(chat);
    assert.equal((await guessAll("ben", gameId, [...missesFor(secret), miss])).result.finished, true);
    assert.deepEqual(shape(await read(game(gameId))), shape(word.finishedGame));
    assert.deepEqual(shape(await read(results(gameId))), shape(word.results));
    assert.deepEqual(shape(await join("ann", gameId)), shape(word.joinGame.replyAfterPlaying));
    assert.deepEqual(sent.map(({token, notification, data}) => [token, notification, data]), [
      ["token-ann", {title: "Family", body: "Ann won Daily Word in 2 guesses"}, {type: "gameResult", chatId: "family"}],
    ]);
    assert.deepEqual(await read(chat), before);
  });

  it("encrypts the card and tells unmuted members that it started", async () => {
    await setMembers(["ann", "ben", "cat"], {mutedBy: {cat: true}});
    await db.doc("config/messageEncryption").set({enabled: true});
    const gameId = await startWord();
    const key = chatKey(process.env.MESSAGE_KEY, "family");
    assert.equal(unseal((await read(card(gameId))).text, key), word.card.text);
    assert.equal(unseal((await read(chat)).lastMessageText, key), word.chatPreview);
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.deepEqual(sent.map(({token, notification}) => [token, notification.body]), [
      ["token-ben", `Ann: ${word.startedNotification}`],
    ]);
  });

  it("counts a guess sent twice at once only once", RACE, async () => {
    const gameId = await startWord();
    await join("ann", gameId);
    const [miss] = missesFor((await read(secrets(gameId))).word);
    const replies = await Promise.all([guess("ann", gameId, miss, 0), guess("ann", gameId, miss, 0)]);
    assert.deepEqual(replies[0], replies[1]);
    assert.deepEqual((await read(secrets(gameId))).guesses.ann, [miss]);
  });

  it("ends once when the last two people find the word together", RACE, async () => {
    const gameId = await startWord();
    const {word: secret} = await read(secrets(gameId));
    await guessAll("ann", gameId, [secret]);
    await Promise.all(["ben", "cat"].map((uid) => join(uid, gameId)));
    const replies = await Promise.all(["ben", "cat"].map((uid) => guess(uid, gameId, secret, 0)));
    assert.deepEqual(replies.map(({result}) => result.finished).sort(), [false, true]);
    assert.deepEqual(Object.keys((await read(results(gameId))).patterns).sort(), ["ann", "ben", "cat"]);
    assert.equal(sent.length, 2);
  });

  it("has one game a day, which everyone who asks for another gets", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startWord();
    const before = await read(chat);
    const again = (uid) => call("startGame", uid, {kind: "wordGuess"});
    assert.deepEqual(await again("ben"), {...word.startGame.replyWhenStarted, gameId});
    const {word: secret} = await read(secrets(gameId));
    await guessAll("ann", gameId, [secret]);
    assert.deepEqual(await again("ann"), {...word.startGame.replyWhenPlayed, gameId});
    assert.deepEqual(await again("ben"), {...word.startGame.replyWhenStarted, gameId});
    assert.equal((await chat.collection("messages").get()).size, 1);
    assert.deepEqual(await read(chat), before);
    await dayPasses();
    const next = await again("ann");
    assert.deepEqual(Object.keys(next), ["gameId"]);
    assert.notEqual(next.gameId, gameId);
    assert.notEqual((await read(secrets(next.gameId))).word, secret);
  });

  it("starts one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "wordGuess"})));
    assert.equal(replies[0].gameId, replies[1].gameId);
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal((await chat.collection("messages").get()).size, 1);
    assert.equal((await chat.collection("games").get()).size, 1);
  });

  it("ends after a day, with nobody told when nobody was done", async () => {
    const unfinished = await startWord();
    await dayPasses();
    const unsolved = await startWord();
    await guessAll("ann", unfinished, missesFor((await read(secrets(unfinished))).word));
    const misses = missesFor((await read(secrets(unsolved))).word);
    await guessAll("ben", unsolved, [...misses, misses[0]]);
    await makeDue(unfinished);
    await makeDue(unsolved);
    await runJob();
    assert.equal((await read(game(unfinished))).status, "finished");
    assert.deepEqual(sent.map(({token, notification}) => [token, notification.body]), [["token-ben", word.resultTexts.nobody]]);
    assert.equal(await reasonOf(guess("ann", unfinished, misses[0], 5)), "ended");
  });

  it("forgets the guesses and tiles of someone who deletes their account", async () => {
    const gameId = await startWord();
    const {word: secret} = await read(secrets(gameId));
    await guessAll("ann", gameId, [secret]);
    await guessAll("ben", gameId, [secret]);
    await deleteAccount("ben");
    for (const ref of [game(gameId), results(gameId), secrets(gameId)]) {
      assert.doesNotMatch(JSON.stringify(await read(ref)), /"ben"/, ref.path);
    }
    assert.deepEqual(await read(results(gameId)), {word: secret, patterns: {ann: ["ccccc"]}});
    assert.deepEqual((await read(secrets(gameId))).guesses, {ann: [secret]});
  });
});

describe("Gem Blitz", () => {
  const gems = contract.gemBlitz;

  it("runs from the card to the result, in the agreed shapes", async () => {
    await db.doc("config/trivia").delete();
    await setMembers(["ann", "ben"]);
    const gameId = await startGems();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: gems.card.text, game: {id: gameId, kind: "gemBlitz"}});
    assert.equal((await read(chat)).lastMessageText, gems.chatPreview);
    assert.deepEqual(shape(await read(results(gameId))), shape(gems.newResults));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(gems.secrets));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${gems.startedNotification}`);

    assert.deepEqual(shape(await join("ann", gameId)), shape(gems.joinGame.replyBeforePlaying));
    assert.deepEqual(await join("ben", gameId), await join("ann", gameId));
    const ann = await playGems("ann", gameId);
    assert.deepEqual(shape(ann.reply), shape(gems.submitGame.reply));
    assert.equal(ann.reply.result.score, ann.score);
    assert.deepEqual(shape(await read(game(gameId))), shape(gems.openGame));
    const ben = await playGems("ben", gameId, -1);
    assert.deepEqual(shape(await read(game(gameId))), shape(gems.finishedGame));
    assert.deepEqual((await read(results(gameId))).scores, {ann: ann.score, ben: ben.score});
    assert.deepEqual(shape(await join("ann", gameId)), shape(gems.joinGame.replyAfterPlaying));
    assert.deepEqual(sent.map(({token}) => token), ["token-ann"]);
    assert.match(sent[0].notification.body, /Gem Blitz with [\d,]+ points$/);
  });

  it("gives a chat one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "gemBlitz"})));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal(replies[0].gameId, replies[1].gameId);
    assert.equal((await chat.collection("messages").get()).size, 1);
    assert.equal((await read(db.doc("gemBlitzHistory/family"))).latest.gameId, replies[0].gameId);
  });

  it("refuses a made-up game and takes the real score over a made-up one", async () => {
    const gameId = await startGems();
    await join("ann", gameId);
    assert.equal(await reasonOf(call("submitGame", "ann", {gameId, moves: Array(20).fill(0), score: 50_000})), "invalid-argument");
    const {moves, score} = await playGems("ann", gameId);
    await join("ben", gameId);
    const {result} = await call("submitGame", "ben", {gameId, moves, score: 50_000});
    assert.equal(result.score, score);
  });

  it("forgets the score of someone who deletes their account", async () => {
    const gameId = await startGems();
    const {score} = await playGems("ann", gameId);
    await playGems("ben", gameId);
    await deleteAccount("ben");
    const {seed} = await read(secrets(gameId));
    assert.deepEqual(await read(results(gameId)), {seed, scores: {ann: score}});
    assert.deepEqual(await read(secrets(gameId)), {chatId: "family", gameId, seed});
    assert.deepEqual((await read(game(gameId))).playedIds, ["ann"]);
  });
});

describe("Word Rush", () => {
  const hunt = contract.wordHunt;
  const startHunt = async (uid = "ann") => (await call("startGame", uid, {kind: "wordHunt"})).gameId;
  /** Joins and sends this many of the words in the grid, the longest first. */
  const playHunt = async (uid, gameId, count = 4) => {
    const {grid} = await join(uid, gameId);
    const words = wordsIn(grid).sort((first, second) => second.length - first.length).slice(0, count);
    return {words, reply: await call("submitGame", uid, {gameId, words, score: 0})};
  };

  it("runs from the card to the result, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startHunt();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: hunt.card.text, game: {id: gameId, kind: "wordHunt"}});
    assert.equal((await read(chat)).lastMessageText, hunt.chatPreview);
    assert.deepEqual(shape(await read(results(gameId))), shape(hunt.newResults));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(hunt.newSecrets));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${hunt.startedNotification}`);

    assert.deepEqual(shape(await join("ann", gameId)), shape(hunt.joinGame.replyBeforePlaying));
    assert.deepEqual((await join("ben", gameId)).grid, (await read(secrets(gameId))).grid);
    const {startedAt} = await read(secrets(gameId));
    const again = await join("ann", gameId);
    assert.ok(again.msLeft < 90_000);
    assert.deepEqual((await read(secrets(gameId))).startedAt, startedAt);
    const ann = await playHunt("ann", gameId);
    assert.deepEqual(shape(ann.reply), shape(hunt.submitGame.reply));
    assert.deepEqual(ann.reply.result.words, ann.words);
    assert.deepEqual(shape(await read(secrets(gameId))), shape(hunt.secrets));
    assert.deepEqual(shape(await read(game(gameId))), shape(hunt.openGame));
    await playHunt("ben", gameId, 0);
    assert.deepEqual(shape(await read(game(gameId))), shape(hunt.finishedGame));
    const {scores, bestWords} = await read(results(gameId));
    assert.deepEqual([scores.ben, bestWords], [0, {ann: ann.words[0]}]);
    assert.deepEqual(sent.map(({token}) => token), ["token-ann"]);
    assert.match(sent[0].notification.body, /won Word Rush with [\d,]+ points$/);
  });

  it("gives a chat one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "wordHunt"})));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal((await read(db.doc("wordHuntHistory/family"))).latest.gameId, replies[0].gameId);
  });

  it("forgets everything of someone who deletes their account", async () => {
    const gameId = await startHunt();
    await playHunt("ann", gameId);
    await playHunt("ben", gameId);
    await deleteAccount("ben");
    const after = await Promise.all([game, results, secrets].map((ref) => read(ref(gameId))));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.equal(after[2].words.ann.length, 4);
  });
});

describe("Four of a Kind", () => {
  const links = contract.links;
  const startLinks = async (uid = "ann") => (await call("startGame", uid, {kind: "links"})).gameId;
  const tryWords = (uid, gameId, words, turn) => call("guessLinks", uid, {gameId, words, turn});
  /** Joins and finds every group, after a mistake with one word of each. */
  const playLinks = async (uid, gameId) => {
    await join(uid, gameId);
    const {groups} = await read(secrets(gameId));
    const tries = [groups.map(({words}) => words[0]), ...groups.map(({words}) => words)];
    let reply;
    for (const [turn, words] of tries.entries()) {
      reply = await tryWords(uid, gameId, words, turn);
    }
    return reply;
  };

  it("runs from the card to the result, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startLinks();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: links.card.text, game: {id: gameId, kind: "links"}});
    assert.equal((await read(chat)).lastMessageText, links.chatPreview);
    assert.deepEqual(shape(await read(results(gameId))), shape(links.newResults));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(links.newSecrets));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${links.startedNotification}`);

    const joined = await join("ann", gameId);
    assert.deepEqual(shape(joined), shape(links.joinGame.replyBeforeGuessing));
    assert.deepEqual((await join("ben", gameId)).board.words, joined.board.words);
    const {startedAt} = await read(secrets(gameId));
    const ann = await playLinks("ann", gameId);
    assert.deepEqual((await read(secrets(gameId))).startedAt, startedAt);
    assert.deepEqual(shape(ann), shape(links.guessLinks.lastReply));
    assert.deepEqual(ann.result.patterns.ann, ["0123", "0000", "1111", "2222", "3333"]);
    assert.deepEqual(shape(await read(game(gameId))), shape(links.openGame));
    await playLinks("ben", gameId);
    assert.deepEqual(shape(await read(game(gameId))), shape(links.finishedGame));
    assert.deepEqual(shape(await read(results(gameId))), shape(links.results));
    assert.deepEqual(sent.map(({token}) => token), ["token-ann"]);
    assert.match(sent[0].notification.body, /at Four of a Kind with all 4 groups$|won Four of a Kind with all 4 groups$/);
  });

  it("counts a try once when it is sent twice together", RACE, async () => {
    const gameId = await startLinks();
    const {words} = (await join("ann", gameId)).board;
    await Promise.all([1, 2].map(() => tryWords("ann", gameId, words.slice(0, 4), 0)));
    assert.equal((await join("ann", gameId)).board.guesses.length, 1);
  });

  it("gives a chat one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "links"})));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal((await read(db.doc("linksHistory/family"))).latest.gameId, replies[0].gameId);
  });

  it("forgets everything of someone who deletes their account", async () => {
    const gameId = await startLinks();
    await playLinks("ann", gameId);
    await playLinks("ben", gameId);
    await deleteAccount("ben");
    const after = await Promise.all([game, results, secrets].map((ref) => read(ref(gameId))));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.equal(after[2].guesses.ann.length, 5);
  });
});

describe("2048 Sprint", () => {
  const sprint = contract.sprint2048;
  const startSprint = async (uid = "ann") => (await call("startGame", uid, {kind: "sprint2048"})).gameId;
  /** Joins and makes this many moves. */
  const playSprint = async (uid, gameId, count = 30) => {
    const {seed} = await join(uid, gameId);
    const played = new SprintGame(seed);
    const moves = Array.from({length: count}, () => [2, 3, 1, 0].find((move) => played.play(move)));
    return {played, moves, reply: await call("submitGame", uid, {gameId, moves, score: 50_000})};
  };

  it("runs from the card to the result, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startSprint();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: sprint.card.text, game: {id: gameId, kind: "sprint2048"}});
    assert.equal((await read(chat)).lastMessageText, sprint.chatPreview);
    assert.deepEqual(shape(await read(results(gameId))), shape(sprint.newResults));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(sprint.newSecrets));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${sprint.startedNotification}`);

    const joined = await join("ann", gameId);
    assert.deepEqual(shape(joined), shape(sprint.joinGame.replyBeforePlaying));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(sprint.secrets));
    const {startedAt} = await read(secrets(gameId));
    assert.equal((await join("ben", gameId)).seed, joined.seed);
    const ann = await playSprint("ann", gameId);
    assert.equal((await read(secrets(gameId))).startedAt.ann, startedAt.ann);
    assert.deepEqual(shape(ann.reply), shape(sprint.submitGame.reply));
    // Not the score that was sent.
    assert.equal(ann.reply.result.score, ann.played.score);
    assert.deepEqual(shape(await read(game(gameId))), shape(sprint.openGame));
    const ben = await playSprint("ben", gameId, 0);
    assert.deepEqual(shape(await read(game(gameId))), shape(sprint.finishedGame));
    const {scores, topTiles} = await read(results(gameId));
    assert.deepEqual(scores, {ann: ann.played.score, ben: 0});
    assert.deepEqual(topTiles, {ann: ann.played.topTile, ben: ben.played.topTile});
    assert.deepEqual(shape(await join("ann", gameId)), shape(sprint.joinGame.replyAfterPlaying));
    assert.deepEqual(sent.map(({token}) => token), ["token-ann"]);
    assert.match(sent[0].notification.body, /won 2048 Sprint with [\d,]+ points$/);
  });

  it("gives a chat one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "sprint2048"})));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal((await read(db.doc("sprint2048History/family"))).latest.gameId, replies[0].gameId);
  });

  it("forgets everything of someone who deletes their account", async () => {
    const gameId = await startSprint();
    const {played} = await playSprint("ann", gameId);
    await playSprint("ben", gameId);
    await deleteAccount("ben");
    const after = await Promise.all([game, results, secrets].map((ref) => read(ref(gameId))));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.equal(after[1].scores.ann, played.score);
  });
});

describe("Doodle Guess", () => {
  const draw = contract.quickDraw;
  const startDraw = async (uid = "ann") => (await call("startGame", uid, {kind: "quickDraw"})).gameId;
  const play = (uid, gameId, action, data = {}) => call("playQuickDraw", uid, {gameId, action, ...data});
  const strokes = (gameId) => game(gameId).collection("strokes");
  const guesses = (gameId) => game(gameId).collection("guesses");
  const watching = (gameId) => game(gameId).collection("watching");
  const voice = (gameId) => game(gameId).collection("voice");
  const signals = (gameId) => game(gameId).collection("voiceSignals");
  const ids = async (collection) => (await collection.get()).docs.map(({id}) => id).sort();
  const drafts = (gameId) => game(gameId).collection("drafts");
  const timeUp = (gameId) => game(gameId).update({"live.endsAt": Timestamp.fromMillis(Date.now() - 5)});
  /** The names of the fields: maps by person have no fixed ones. */
  const fields = (document) => [Object.keys(document).sort(), Object.keys(document.live ?? {}).sort()];

  it("runs from the card to the result, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startDraw();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: draw.card.text, game: {id: gameId, kind: "quickDraw"}});
    assert.equal((await read(chat)).lastMessageText, draw.chatPreview);
    assert.deepEqual(shape(await read(game(gameId))), shape(draw.newGame));
    assert.deepEqual(shape(await read(results(gameId))), shape(draw.newResults));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(draw.newSecrets));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${draw.startedNotification}`);

    await play("ann", gameId, "join");
    assert.deepEqual(shape(await play("ben", gameId, "join")), shape(draw.join.reply));
    assert.deepEqual(fields(await read(game(gameId))), fields(draw.drawingGame));
    assert.equal(shape((await read(game(gameId))).live.endsAt), "time");
    const forDrawer = await play("ann", gameId, "join");
    assert.deepEqual(shape(forDrawer), shape(draw.join.replyToDrawer));
    assert.equal((await read(secrets(gameId))).word, forDrawer.word);
    assert.deepEqual(shape((await watching(gameId).doc("ann").get()).data()), shape(draw.watching));

    await strokes(gameId).doc("1_0_0").set({...draw.stroke.data, round: 1, part: 0});
    await drafts(gameId).doc("ben").set({...draw.draft.data, round: 1});
    assert.deepEqual(shape(await play("ben", gameId, "guess", {round: 1, guess: "nonsense"})), shape(draw.guess.replyWhenWrong));
    assert.deepEqual(shape((await guesses(gameId).get()).docs[0].data()), shape(draw.wrongGuess));
    assert.deepEqual(shape(await play("ben", gameId, "guess", {round: 1, guess: forDrawer.word})), shape(draw.guess.replyWhenRight));
    assert.deepEqual(shape(await play("ben", gameId, "guess", {round: 1, guess: forDrawer.word})), shape(draw.guess.replyWhenOver));
    assert.deepEqual(fields(await read(game(gameId))), fields(draw.revealGame));

    await timeUp(gameId);
    await play("ann", gameId, "next");
    assert.equal((await read(game(gameId))).live.round, 2);
    assert.equal((await strokes(gameId).get()).size + (await guesses(gameId).get()).size + (await drafts(gameId).get()).size, 0);
    const {words, latest} = await read(db.doc("quickDrawHistory/family"));
    assert.deepEqual([words.length, latest.gameId], [2, gameId]);

    await strokes(gameId).doc("2_0_0").set({...draw.stroke.data, round: 2, part: 0});
    await game(gameId).update({"live.round": 10, "live.phase": "reveal"});
    // Ben closed the app a while ago.
    await watching(gameId).doc("ben").set({at: Timestamp.fromMillis(Date.now() - 60_000)});
    await timeUp(gameId);
    await play("ann", gameId, "next");
    assert.deepEqual(fields(await read(game(gameId))), fields(draw.finishedGame));
    assert.deepEqual(Object.keys(await read(results(gameId))).sort(), Object.keys(draw.results).sort());
    assert.equal((await strokes(gameId).get()).size + (await watching(gameId).get()).size, 0);
    assert.deepEqual(sent.map(({token}) => token), ["token-ben"]);
    assert.match(sent[0].notification.body, /^Ben won Doodle Guess with \d+ points$/);
  });

  it("waits in the lobby for the host, in the agreed shapes", async () => {
    const lobby = (uid, action) => play(uid, gameId, action, {lobby: true});
    const gameId = await startDraw();
    for (const uid of ["ann", "ben", "cat"]) {
      await lobby(uid, "join");
    }
    await play("cat", gameId, "leave");
    const waiting = await read(game(gameId));
    assert.deepEqual(waiting.live, draw.lobbyGame.live);
    assert.deepEqual(fields(waiting), fields(draw.lobbyGame));
    assert.deepEqual(await ids(watching(gameId)), ["ann", "ben"]);
    await assert.rejects(lobby("ben", "start"), ({details}) => details.reason === "notHost");
    await lobby("cat", "join");
    await deleteAccount("ann");
    const after = await read(game(gameId));
    assert.deepEqual(after.live.lobby, {host: null, here: ["ben", "cat"], hosts: ["ben", "cat"]});
    await lobby("cat", "next");
    assert.equal((await read(game(gameId))).live.lobby.host, "ben");
    await lobby("ben", "start");
    assert.deepEqual(fields(await read(game(gameId))), fields(draw.drawingGame));
  });

  it("starts one game, begins each round once, and has one winner when calls meet", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "quickDraw"})));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    const [{gameId}] = replies;
    await Promise.all(["ann", "ben", "cat"].map((uid) => play(uid, gameId, "join")));
    let {live} = await read(game(gameId));
    assert.deepEqual([live.round, live.phase], [1, "drawing"]);
    const others = ["ann", "ben", "cat"].filter((uid) => uid !== live.drawerId);
    const {word} = await read(secrets(gameId));
    const judged = await Promise.all(others.map((uid) => play(uid, gameId, "guess", {round: 1, guess: word})));
    assert.equal(judged.filter(({correct}) => correct).length, 1);
    await timeUp(gameId);
    await Promise.all(["ann", "ben", "cat"].map((uid) => play(uid, gameId, "next")));
    ({live} = await read(game(gameId)));
    assert.deepEqual([live.round, live.phase], [2, "drawing"]);
  });

  it("ends and cleans up a game everyone left", async () => {
    const gameId = await startDraw();
    await play("ann", gameId, "join");
    await play("ben", gameId, "join");
    await strokes(gameId).doc("1_0_0").set({...draw.stroke.data, round: 1, part: 0});
    await drafts(gameId).doc("ben").set({...draw.draft.data, round: 1});
    await makeDue(gameId);
    await runJob();
    assert.equal((await read(game(gameId))).status, "finished");
    assert.equal((await strokes(gameId).get()).size + (await drafts(gameId).get()).size, 0);
  });

  it("deletes signals when a game ends, and what is left of its voice chat when the next one starts", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startDraw();
    const old = Timestamp.fromMillis(Date.now() - 90_000);
    await voice(gameId).doc("ann").set({...draw.voice, at: Timestamp.now()});
    await voice(gameId).doc("ben").set({...draw.voice, at: old});
    await signals(gameId).doc("x1").set({...draw.voiceSignals.offer, createdAt: Timestamp.now()});
    await makeDue(gameId);
    await runJob();
    // Ann still talks at the scores.
    assert.deepEqual([await ids(signals(gameId)), await ids(voice(gameId))], [[], ["ann", "ben"]]);
    await signals(gameId).doc("new").set({...draw.voiceSignals.offer, createdAt: Timestamp.now()});
    await signals(gameId).doc("old").set({...draw.voiceSignals.candidate, createdAt: old});
    assert.notEqual(await startDraw(), gameId);
    assert.deepEqual([await ids(signals(gameId)), await ids(voice(gameId))], [["new"], ["ann"]]);
  });

  it("forgets everything of someone who deletes their account, and goes on without them", async () => {
    const gameId = await startDraw();
    for (const uid of ["ann", "ben"]) {
      await voice(gameId).doc(uid).set({...draw.voice, at: Timestamp.now()});
    }
    for (const [from, to] of [["ann", "ben"], ["ben", "ann"], ["ann", "cat"]]) {
      await signals(gameId).doc(`${from}-${to}`).set({...draw.voiceSignals.offer, from, to});
    }
    for (const uid of ["ann", "ben", "cat"]) {
      await play(uid, gameId, "join");
    }
    await play("ben", gameId, "guess", {round: 1, guess: "nonsense"});
    await play("ben", gameId, "guess", {round: 1, guess: (await read(secrets(gameId))).word});
    await timeUp(gameId);
    await play("ann", gameId, "next");
    assert.equal((await read(game(gameId))).live.drawerId, "ben");
    await drafts(gameId).doc("ben").set({...draw.draft.data, round: 2});
    await deleteAccount("ben");
    const after = await Promise.all([game, results, secrets].map((ref) => read(ref(gameId))));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.equal((await guesses(gameId).get()).size + (await drafts(gameId).get()).size, 0);
    assert.deepEqual([await ids(voice(gameId)), await ids(signals(gameId))], [["ann"], ["ann-cat"]]);
    assert.deepEqual((await watching(gameId).get()).docs.map(({id}) => id).sort(), ["ann", "cat"]);
    await play("ann", gameId, "next");
    await timeUp(gameId);
    await play("ann", gameId, "next");
    const {live} = await read(game(gameId));
    assert.deepEqual([live.phase, live.drawerId], ["drawing", "cat"]);
  });
});

describe("Mini Sudoku", () => {
  const sudoku = contract.sudokuMini;
  const startSudoku = async (uid = "ann") => (await call("startGame", uid, {kind: "sudokuMini"})).gameId;
  const solve = async (uid, gameId, mistakes = 0) => {
    await join(uid, gameId);
    const {solution: board} = await read(secrets(gameId));
    return call("submitGame", uid, {gameId, board, mistakes, hints: 0});
  };

  it("runs from the card to the result, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await startSudoku();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: sudoku.card.text, game: {id: gameId, kind: "sudokuMini"}});
    assert.equal((await read(chat)).lastMessageText, sudoku.chatPreview);
    assert.deepEqual(shape(await read(results(gameId))), shape(sudoku.newResults));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(sudoku.newSecrets));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${sudoku.startedNotification}`);

    const joined = await join("ann", gameId);
    assert.deepEqual(shape(joined), shape(sudoku.joinGame.replyBeforePlaying));
    assert.deepEqual(shape(await read(secrets(gameId))), shape(sudoku.secrets));
    const {startedAt} = await read(secrets(gameId));
    assert.equal((await join("ben", gameId)).puzzle, joined.puzzle);
    const ann = await solve("ann", gameId, 2);
    assert.equal((await read(secrets(gameId))).startedAt.ann, startedAt.ann);
    assert.deepEqual(shape(ann), shape(sudoku.submitGame.reply));
    assert.ok(ann.result.seconds.ann >= 20);
    assert.deepEqual(shape(await read(game(gameId))), shape(sudoku.openGame));
    await solve("ben", gameId);
    assert.deepEqual(shape(await read(game(gameId))), shape(sudoku.finishedGame));
    assert.deepEqual((await read(results(gameId))).mistakes, {ann: 2, ben: 0});
    assert.deepEqual(shape(await join("ann", gameId)), shape(sudoku.joinGame.replyAfterPlaying));
    assert.deepEqual(sent.map(({token}) => token), ["token-ann"]);
    assert.match(sent[0].notification.body, /won Mini Sudoku in \d+:\d\d$/);
  });

  it("gives a chat one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map((uid) => call("startGame", uid, {kind: "sudokuMini"})));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal((await read(db.doc("sudokuMiniHistory/family"))).latest.gameId, replies[0].gameId);
  });

  it("forgets everything of someone who deletes their account", async () => {
    const gameId = await startSudoku();
    await solve("ann", gameId, 1);
    await solve("ben", gameId);
    await deleteAccount("ben");
    const after = await Promise.all([game, results, secrets].map((ref) => read(ref(gameId))));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.equal(after[1].mistakes.ann, 1);
  });
});

describe("Word Fuse", () => {
  const bomb = contract.wordBomb;
  const startBomb = (uid = "ann") => call("startGame", uid, {kind: "wordBomb"});
  const act = (uid, gameId, action, data = {}) => call("playWordBomb", uid, {gameId, action, ...data});
  const words = readFileSync(new URL("../functions/words/wordHunt.txt", import.meta.url), "utf8").trim().split("\n");
  /** As if the fuse had burned down. */
  const burnDown = (gameId) => game(gameId).update({"bomb.startsAt": 0, "bomb.endsAt": 0});
  const playing = async () => {
    await setMembers(["ann", "ben"]);
    const {gameId} = await startBomb();
    await act("ann", gameId, "join");
    await act("ben", gameId, "join");
    await act("ann", gameId, "start");
    return gameId;
  };

  it("runs from the card to the end of a round, in the agreed shapes", async () => {
    await setMembers(["ann", "ben"]);
    const {gameId} = await startBomb();
    const {createdAt: sentAt, ...cardFields} = await read(card(gameId));
    assert.deepEqual(cardFields, {senderId: "ann", type: "text", text: bomb.card.text, game: {id: gameId, kind: "wordBomb"}});
    assert.equal((await read(chat)).lastMessageText, bomb.chatPreview);
    assert.deepEqual(shape(await read(game(gameId))), shape(bomb.newGame));
    await functions.onMessageCreated.run({params: {chatId: "family", messageId: gameId}, data: await card(gameId).get()});
    assert.equal(sent.pop().notification.body, `Ann: ${bomb.startedNotification}`);

    assert.deepEqual(shape(await act("ann", gameId, "join")), shape(bomb.playWordBomb.reply));
    await act("ben", gameId, "join");
    await act("ann", gameId, "start");
    const first = (await read(game(gameId))).bomb;
    assert.deepEqual(shape(await act(first.turnUid, gameId, "word", {turn: first.turn, word: "zzzz"})), shape(bomb.playWordBomb.replyWithProblem));
    const word = words.find((each) => each.includes(first.combo));
    assert.equal((await act(first.turnUid, gameId, "word", {turn: first.turn, word})).problem, undefined);
    const second = (await read(game(gameId))).bomb;
    assert.deepEqual(Object.keys(second).sort(), Object.keys(bomb.afterAWord).sort());
    assert.deepEqual(second.last, {kind: "word", uid: first.turnUid, word});
    for (let booms = 0; booms < 6; booms += 1) {
      const {phase, turn} = (await read(game(gameId))).bomb;
      if (phase === "round") {
        await burnDown(gameId);
        await act("ben", gameId, "boom", {turn});
      }
    }
    const over = await read(game(gameId));
    assert.equal(over.bomb.phase, "waiting");
    assert.deepEqual(over.bomb.wins, {[over.bomb.winner]: 1});
    assert.deepEqual([...over.playedIds].sort(), ["ann", "ben"]);
    await makeDue(gameId);
    await runJob();
    assert.equal((await read(game(gameId))).status, "finished");
    assert.deepEqual(sent, []);
  });

  it("waits in the lobby for the host, in the agreed shapes", async () => {
    const {gameId} = await startBomb();
    await act("ann", gameId, "join", {lobby: true});
    await act("ben", gameId, "join", {lobby: true});
    const {bomb: waiting} = await read(game(gameId));
    assert.deepEqual(shape(waiting), shape(bomb.inTheLobby));
    assert.equal(waiting.host, "ann");
    await assert.rejects(act("ben", gameId, "start"), ({details}) => details.reason === "notHost");
    await act("ann", gameId, "start");
    assert.deepEqual(Object.keys((await read(game(gameId))).bomb).sort(), Object.keys(bomb.afterAWord).sort());
  });

  it("takes one life when every app says at once that it went off", RACE, async () => {
    const gameId = await playing();
    await burnDown(gameId);
    const {turn, turnUid} = (await read(game(gameId))).bomb;
    await Promise.all(["ann", "ben", "ann", "ben"].map((uid) => act(uid, gameId, "boom", {turn})));
    const after = (await read(game(gameId))).bomb;
    assert.deepEqual([after.turn, after.lives[turnUid]], [turn + 1, 2]);
  });

  it("gives a chat one game when two people start it together", RACE, async () => {
    const replies = await Promise.all(["ann", "ben"].map(startBomb));
    assert.deepEqual(replies.map(({already}) => already ?? "new").sort(), ["new", "started"]);
    assert.equal(replies[0].gameId, replies[1].gameId);
  });

  it("ends an old game when a new one starts", async () => {
    const gameId = await playing();
    await game(gameId).update({"bomb.activeAt": 0});
    const {gameId: next} = await startBomb("ben");
    assert.notEqual(next, gameId);
    assert.equal((await read(game(gameId))).status, "finished");
  });

  it("forgets everything of someone who deletes their account", async () => {
    const gameId = await playing();
    await deleteAccount("ben");
    const after = await read(game(gameId));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.equal(after.bomb.winner, "ann");
  });
});

describe("Play Again", () => {
  const {playAgain} = contract;
  const again = (uid, rematchOf, kind = "trivia") => (
    call("startGame", uid, {kind, rematchOf, ...(kind === "trivia" ? {level: "easy"} : {})})
  );
  const finish = (gameId) => game(gameId).update({status: "finished", finishBy: FieldValue.delete()});
  const cards = async () => (await chat.collection("messages").get()).size;

  it("gives everyone the same new game, of every kind", RACE, async () => {
    for (const kind of ["trivia", "gemBlitz", "wordHunt", "sprint2048", "wordBomb", "quickDraw"]) {
      const {gameId} = await call("startGame", "ann", {kind, level: "easy"});
      await finish(gameId);
      const before = await cards();
      const replies = await Promise.all(["ann", "ben", "cat"].map((uid) => again(uid, gameId, kind)));
      const rematch = replies[0].gameId;
      assert.notEqual(rematch, gameId);
      for (const reply of replies) {
        assert.deepEqual(shape(reply), shape(playAgain.reply));
        assert.equal(reply.gameId, rematch);
      }
      assert.equal(await cards(), before + 1);
      assert.equal((await read(game(gameId))).rematchGameId, rematch);
      assert.equal((await read(game(rematch))).status, "open");
    }
  });

  it("leaves the chat's game of the day as it was", async () => {
    const gameId = await startGems();
    await playGems("ann", gameId);
    const {gameId: rematch} = await again("ann", gameId, "gemBlitz");
    assert.notEqual(rematch, gameId);
    assert.deepEqual(await call("startGame", "ann", {kind: "gemBlitz"}), {gameId, already: "played"});
    // Ben is still at the first one, and comes along once he is done.
    await playGems("ben", gameId);
    assert.equal((await again("ben", gameId, "gemBlitz")).gameId, rematch);
  });

  it("goes on to the last rematch that someone can still play", async () => {
    const first = await start();
    await finish(first);
    const {gameId: second} = await again("ann", first);
    await play("ann", second);
    const {gameId: third} = await again("ann", first);
    assert.equal((await read(game(first))).rematchGameId, second);
    assert.equal((await read(game(second))).rematchGameId, third);
    assert.equal((await again("ben", first)).gameId, second);
    await finish(second);
    assert.equal((await again("ben", first)).gameId, third);
  });

  it("replaces a rematch whose card was deleted", async () => {
    const first = await start();
    await finish(first);
    const {gameId: gone} = await again("ann", first);
    await deleteCard(gone);
    const {gameId: next} = await again("ben", first);
    assert.notEqual(next, gone);
    assert.equal((await again("ann", first)).gameId, next);
  });

  it("joins the live game a chat is playing already", async () => {
    for (const kind of ["wordBomb", "quickDraw"]) {
      const {gameId: old} = await call("startGame", "ann", {kind});
      await finish(old);
      const {gameId: current} = await call("startGame", "ben", {kind});
      assert.equal((await again("ann", old, kind)).gameId, current);
    }
  });
});

describe("the job that ends games", () => {
  it("ends only what is due, once", async () => {
    const [due, later] = [await start(), await start()];
    await play("ann", due);
    await play("ann", later);
    await makeDue(due);
    await game(later).update({finishBy: Timestamp.fromMillis(Date.now() + 60_000)});
    await runJob();
    await runJob();
    assert.equal((await read(game(due))).status, "finished");
    assert.equal((await read(game(due))).finishBy, undefined);
    assert.equal((await read(game(later))).status, "open");
    assert.deepEqual(sent.map(({token}) => token), ["token-ann"]);
  });

  it("ends a game with a deleted card without telling anyone", async () => {
    const gameId = await start();
    await play("ann", gameId);
    await deleteCard(gameId);
    await makeDue(gameId);
    await runJob();
    assert.equal((await read(game(gameId))).status, "finished");
    assert.equal((await db.collectionGroup("games").where("finishBy", "<=", Timestamp.now()).get()).size, 0);
    assert.deepEqual(sent, []);
  });

  it("goes on with the other games when one can't be ended", async () => {
    // Not in any chat, so ending it fails. Due longest, so it comes first.
    const broken = db.doc("games/broken");
    await broken.set({status: "open", finishBy: Timestamp.fromMillis(0)});
    const fine = await start();
    await makeDue(fine);
    await runJob();
    assert.equal((await read(broken)).status, "open");
    assert.equal((await read(game(fine))).status, "finished");
  });
});

describe("a push that fails", () => {
  it("doesn't undo the answers", async () => {
    await setMembers(["ann", "ben"]);
    const gameId = await start();
    await play("ann", gameId);
    failSending = true;
    assert.equal((await play("ben", gameId)).finished, true);
    assert.equal((await read(game(gameId))).status, "finished");
  });
});

describe("deleting an account", () => {
  it("removes the person from every game and nobody else", async () => {
    await setMembers(["ann", "ben", "cat"]);
    const open = await start();
    await play("ben", open);
    const finished = await start();
    for (const uid of ["ann", "ben", "cat"]) {
      await play(uid, finished);
    }
    const deleted = await start();
    await play("ben", deleted);
    await deleteCard(deleted);
    const refs = [open, finished, deleted].flatMap((id) => [game(id), results(id), secrets(id)]);
    const annBefore = [(await read(results(finished))).scores.ann, (await read(secrets(finished))).picks.ann];
    // From a chat they had left before.
    await setMembers(["ann", "cat"]);

    await deleteAccount("ben");
    const after = await Promise.all(refs.map(read));
    assert.doesNotMatch(JSON.stringify(after), /"ben"/);
    assert.deepEqual((await read(game(finished))).playedIds, ["ann", "cat"]);
    assert.deepEqual([(await read(results(finished))).scores.ann, (await read(secrets(finished))).picks.ann], annBefore);
    await deleteAccount("ben");
    assert.deepEqual(await Promise.all(refs.map(read)), after);
  });

  it("frees the place in a full game", async () => {
    await setMembers(people(16));
    const gameId = await start("p0");
    for (const uid of people(16)) {
      await join(uid, gameId);
    }
    await setMembers(["ann", ...people(16).slice(1)]);
    assert.equal(await reasonOf(join("ann", gameId)), "full");
    await deleteAccount("p3");
    assert.equal(await reasonOf(join("ann", gameId)), "done");
  });

  it("deletes how many games they started", async () => {
    await start("ben");
    await deleteAccount("ben");
    assert.equal(await read(db.doc("gameRateLimits/ben")), undefined);
  });
});
