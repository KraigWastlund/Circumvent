import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {
  AWAY_FUSE_MS,
  BOOM_PAUSE_MS,
  bombCardText,
  COMBOS,
  COUNTDOWN_MS,
  fuseMs,
  goOff,
  GRACE_MS,
  leaveCircle,
  LIVES,
  LONGEST_FUSE_MS,
  newBomb,
  nextCombo,
  playWord,
  SHORTEST_FUSE_MS,
  startRound,
  withoutPerson,
  WORDS_PER_LEVEL,
  type Bomb,
} from "../src/wordBomb";
import {isDictionaryWord} from "../src/wordHunt";

const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8")).wordBomb;
const words = readFileSync(resolve(__dirname, "../../words/wordHunt.txt"), "utf8").trim().split("\n");
const NOW = 1_000_000;
const FIRST = () => 0;
const ALL = ["ann", "ben", "cat"];

const round = (people = ALL, circle = people) => startRound({...newBomb(NOW), circle}, people, NOW, FIRST)!;
/** Lets the fuse of the current turn burn down. */
const boom = (bomb: Bomb, active = ALL) => goOff(bomb, bomb.turn, active, bomb.endsAt + GRACE_MS, FIRST)!;
/** The bomb's player finds an unused word. */
const find = (bomb: Bomb, now = bomb.startsAt) => {
  const word = words.find((each) => each.includes(bomb.combo!) && !bomb.usedWords.includes(each))!;
  const next = playWord(bomb, {uid: bomb.turnUid!, turn: bomb.turn, word}, ALL, now, FIRST);
  assert.ok(typeof next !== "string", String(next));
  return next;
};

describe("letters and fuses", () => {
  it("only asks for letters that many words have", () => {
    for (const combo of COMBOS.flat()) {
      assert.match(combo, /^[a-z]{2,5}$/);
      const count = words.filter((word) => word.includes(combo)).length;
      assert.ok(count >= 200, `${combo}: ${count}`);
    }
    assert.equal(new Set(COMBOS.flat()).size, COMBOS.flat().length);
  });

  it("gets harder and faster with every word, up to a point", () => {
    assert.ok(COMBOS[0].includes(nextCombo(WORDS_PER_LEVEL - 1, null, Math.random)));
    assert.ok(COMBOS[1].includes(nextCombo(WORDS_PER_LEVEL, null, Math.random)));
    assert.ok(COMBOS[2].includes(nextCombo(500, null, () => 0.999)));
    assert.equal(fuseMs(0), LONGEST_FUSE_MS);
    assert.ok(fuseMs(1) < fuseMs(0));
    assert.equal(fuseMs(500), SHORTEST_FUSE_MS);
  });

  it("never gives the same letters twice in a row", () => {
    assert.notEqual(nextCombo(0, COMBOS[0][0], FIRST), COMBOS[0][0]);
  });

  it("knows the first, the last and no made-up word", () => {
    assert.ok([words[0], words[words.length - 1], "station"].every(isDictionaryWord));
    assert.ok(!["", "zzzzz", "aaa", "stationx"].some(isDictionaryWord));
  });
});

describe("a round", () => {
  it("needs two people and starts after a countdown", () => {
    assert.equal(startRound(newBomb(NOW), ["ann"], NOW, FIRST), undefined);
    const bomb = round();
    assert.deepEqual(bomb.lives, {ann: LIVES, ben: LIVES, cat: LIVES});
    assert.deepEqual([bomb.turnUid, bomb.startsAt, bomb.endsAt], ["ann", NOW + COUNTDOWN_MS, NOW + COUNTDOWN_MS + LONGEST_FUSE_MS]);
  });

  it("goes around with each word", () => {
    const bomb = find(find(find(round())));
    assert.equal(bomb.turnUid, "ann");
    assert.equal(bomb.usedWords.length, 3);
    assert.deepEqual(bomb.heard, ALL);
    assert.equal(bomb.last?.kind, "word");
  });

  it("refuses words that don't fit, and leaves the bomb there", () => {
    const bomb = {...round(), combo: "st", usedWords: ["stone"]};
    const play = (word: string, uid = "ann", turn = bomb.turn, now = bomb.endsAt) => playWord(bomb, {uid, turn, word}, ALL, now, FIRST);
    assert.equal(play("winter"), "missesCombo");
    assert.equal(play("stone"), "usedWord");
    assert.equal(play("stzz"), "notAWord");
    assert.equal(play("st"), "notAWord");
    assert.equal(play("station", "ben"), "tooLate");
    assert.equal(play("station", "ann", bomb.turn - 1), "tooLate");
    assert.equal(play("station", "ann", bomb.turn, bomb.endsAt + GRACE_MS + 1), "tooLate");
    assert.equal(typeof play("station", "ann", bomb.turn, bomb.endsAt + GRACE_MS), "object");
    assert.deepEqual(contract.problems, ["missesCombo", "usedWord", "notAWord", "tooLate"]);
  });

  it("takes a life once the fuse has burned down, and only once", () => {
    const bomb = round();
    assert.equal(goOff(bomb, bomb.turn, ALL, bomb.endsAt + GRACE_MS - 1, FIRST), undefined);
    const after = boom(bomb);
    assert.deepEqual(after.lives, {ann: 2, ben: 3, cat: 3});
    assert.deepEqual([after.turnUid, after.last], ["ben", {kind: "boom", uid: "ann", combo: bomb.combo}]);
    assert.equal(after.startsAt, bomb.endsAt + GRACE_MS + BOOM_PAUSE_MS);
    assert.equal(goOff(after, bomb.turn, ALL, after.endsAt + GRACE_MS, FIRST), undefined);
  });

  it("skips who is out, and ends with the last one", () => {
    let bomb = {...round(), lives: {ann: 1, ben: 1, cat: 2}};
    bomb = boom(bomb) as typeof bomb;
    bomb = find(bomb) as typeof bomb;
    bomb = find(bomb) as typeof bomb;
    assert.equal(bomb.turnUid, "ben");
    const over = boom(bomb);
    assert.deepEqual([over.phase, over.winner, over.turnUid, over.combo], ["waiting", "cat", null, null]);
    assert.deepEqual(over.wins, {cat: 1});
    // Ann never found a word. If her app is still open, it joins again.
    assert.deepEqual(over.circle, ["ben", "cat"]);
    const next = startRound(over, ["cat", "ben"], NOW, FIRST)!;
    assert.deepEqual([next.round, next.usedWords, next.winner, next.last], [2, [], null, null]);
    assert.ok(next.turn > over.turn);
  });

  it("keeps who came during the round for the next one", () => {
    const bomb = {...round(["ann", "ben"], ["ann", "ben", "cat"]), lives: {ann: 1, ben: 1}};
    const over = boom(bomb);
    assert.deepEqual(over.circle, ["cat"]);
  });

  it("doesn't wait long for who closed the game", () => {
    const bomb = leaveCircle(round(), "ann", NOW);
    assert.equal(bomb.endsAt, bomb.startsAt + AWAY_FUSE_MS);
    const later = leaveCircle(round(), "ben", NOW);
    assert.equal(later.endsAt, round().endsAt);
    const theirs = find(later);
    assert.deepEqual([theirs.turnUid, theirs.endsAt - theirs.startsAt], ["ben", AWAY_FUSE_MS]);
    // Leaving never makes a fuse longer.
    const almost = round();
    assert.equal(leaveCircle(almost, "ann", almost.endsAt - 100).endsAt, almost.endsAt);
  });

  it("goes on without who left the chat", () => {
    const after = boom(round(), ["ann", "cat"]);
    assert.deepEqual([after.turnUid, after.lives.ben], ["cat", 0]);
    assert.equal(boom(round(["ann", "ben"]), ["ann"]).winner, "ann");
    assert.equal(boom(round(["ann", "ben"]), []).winner, null);
  });
});

describe("a deleted account", () => {
  it("leaves no trace, and gives the bomb to the next one", () => {
    const bomb = {...find(find(find(round()))), wins: {ann: 2, ben: 1}};
    const after = withoutPerson(bomb, "ann", NOW, FIRST);
    assert.doesNotMatch(JSON.stringify(after), /"ann"/);
    assert.deepEqual([after.turnUid, after.phase, after.wins], ["ben", "round", {ben: 1}]);
  });

  it("ends the round when one person is left", () => {
    const after = withoutPerson(round(["ann", "ben"]), "ben", NOW, FIRST);
    assert.deepEqual([after.phase, after.winner, after.wins], ["waiting", "ann", {ann: 1}]);
    assert.deepEqual(withoutPerson(after, "ann", NOW, FIRST).winner, null);
    const {host, seen, circle} = withoutPerson(contract.inTheLobby, "ann", NOW, FIRST);
    assert.deepEqual([host, Object.keys(seen!), circle], [null, ["ben"], ["ben"]]);
  });
});

it("has text for older apps", () => {
  assert.equal(bombCardText("Ann"), contract.card.text);
});
