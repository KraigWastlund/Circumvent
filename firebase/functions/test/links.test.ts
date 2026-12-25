import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {isLinksDone, linksCardText, linksResultText, linksWinnersOf, puzzleFor, secondsSince} from "../src/links";
import {PUZZLES} from "../src/linksPuzzles";

const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8")).links;

describe("the puzzles", () => {
  it("have four groups of four different words that fit on a tile", () => {
    assert.ok(PUZZLES.length >= 100);
    for (const puzzle of PUZZLES) {
      const words = puzzle.flatMap((group) => group.words);
      const about = JSON.stringify(puzzle);
      assert.deepEqual(puzzle.map((group) => group.words.length), [4, 4, 4, 4], about);
      assert.equal(new Set(words.map((word) => word.toLowerCase())).size, 16, about);
      assert.ok(words.every((word) => word.length <= 12 && word === word.trim() && word.length > 0), about);
      assert.ok(puzzle.every(({name}) => name.length > 0 && name.length <= 30), about);
    }
    assert.equal(new Set(PUZZLES.map((puzzle) => JSON.stringify(puzzle))).size, PUZZLES.length);
  });

  it("don't have a word that is known to fit another group as well", () => {
    // Groups with the same name in other puzzles say what else belongs in them.
    const known = new Map<string, Set<string>>();
    for (const {name, words} of PUZZLES.flat()) {
      known.set(name, new Set([...known.get(name) ?? [], ...words]));
    }
    for (const puzzle of PUZZLES) {
      for (const group of puzzle) {
        for (const other of puzzle.filter((each) => each !== group)) {
          assert.deepEqual(other.words.filter((word) => known.get(group.name)!.has(word)), [], `${group.name} / ${other.name}`);
        }
      }
    }
  });
});

describe("the puzzle of the day", () => {
  const days = (count: number) => Array.from({length: count}, (_, index) => new Date(Date.UTC(2026, 11, 25 + index)).toISOString().slice(0, 10));

  it("is the same all day, and comes back only after all others", () => {
    assert.equal(puzzleFor("chat1", "2026-12-25"), puzzleFor("chat1", "2026-12-25"));
    assert.equal(new Set(days(PUZZLES.length).map((day) => puzzleFor("chat1", day))).size, PUZZLES.length);
  });

  it("differs between chats", () => {
    const chats = Array.from({length: 50}, (_, index) => `chat-${index * 7919}`);
    assert.ok(new Set(chats.map((chatId) => puzzleFor(chatId, "2026-12-25"))).size > 20);
  });
});

describe("the end", () => {
  it("comes with the fourth group or the fourth mistake", () => {
    assert.ok(!isLinksDone([]));
    assert.ok(!isLinksDone(["0123", "0001", "0123", "0000", "1111", "2222"]));
    assert.ok(isLinksDone(["0123", "0001", "0123", "0000", "1111", "2222", "3333"]));
    assert.ok(isLinksDone(["0123", "0001", "0123", "0000", "1123"]));
  });

  it("ranks by groups, then mistakes, then time", () => {
    for (const {about, patterns, seconds, winners} of contract.winners) {
      assert.deepEqual(linksWinnersOf(["ann", "ben"], patterns, seconds), winners, about);
    }
    assert.deepEqual(linksWinnersOf([], {}, {}), []);
  });

  it("counts whole seconds, whatever the clock does", () => {
    assert.deepEqual([5000, 5999, 6000, 4000].map((now) => secondsSince(5000, now)), [0, 0, 1, 0]);
    assert.equal(secondsSince(undefined, 5000), 0);
  });
});

describe("wording", () => {
  it("is as agreed", () => {
    const {one, two, three, nobody} = contract.resultTexts;
    assert.equal(linksResultText(["Ann"], 4), one);
    assert.equal(linksResultText(["Ann", "Ben"], 4), two);
    assert.equal(linksResultText(["Ann", "Ben", "Cat"], 2), three);
    assert.equal(linksResultText([], 0), nobody);
    assert.equal(linksCardText("Ann"), contract.card.text);
  });
});
