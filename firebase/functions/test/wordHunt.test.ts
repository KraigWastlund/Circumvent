import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {ENOUGH_WORDS, huntCardText, huntMsLeft, huntOf, huntResultText, isInGrid, LONG_WORD, newGrid, pointsFor, wordsIn} from "../src/wordHunt";

const readJson = (name: string) => JSON.parse(readFileSync(resolve(__dirname, `../../../tests/${name}.json`), "utf8"));
const contract = readJson("gameContract").wordHunt;
const examples: Array<{grid: string[]; words: string[]; points: number}> = readJson("wordHunt").grids;
const GRID = examples[0].grid;

describe("words in a grid", () => {
  it("are the same as in the examples", () => {
    for (const {grid, words, points} of examples) {
      assert.deepEqual(wordsIn(grid), words);
      assert.equal(words.reduce((sum, word) => sum + pointsFor(word), 0), points);
    }
  });

  it("go from neighbor to neighbor and use a tile once", () => {
    // s t a r
    // e l i n
    // d qu o g
    // e a r t
    for (const word of ["star", "tequila", "quilt", "ring", "del"]) {
      assert.ok(isInGrid(word, GRID), word);
    }
    // Not next to each other, a tile twice, around the edge, half of the Qu tile.
    for (const word of ["sat", "stats", "gate", "eqa", ""]) {
      assert.ok(!isInGrid(word, GRID), word);
    }
  });

  it("are worth more the longer they are, with Qu as two letters", () => {
    assert.deepEqual(["at", "tan", "star", "quilt", "sequin", "tequila", "delating", "vanadates"].map(pointsFor),
      [0, 100, 400, 800, 1400, 1800, 2200, 2200]);
  });
});

describe("a new grid", () => {
  it("has plenty to find", () => {
    for (let count = 0; count < 10; count += 1) {
      const grid = newGrid(Math.random);
      assert.equal(grid.length, 16);
      assert.ok(grid.every((tile) => /^([a-pr-z]|qu)$/.test(tile)));
      const words = wordsIn(grid);
      assert.ok(words.length >= ENOUGH_WORDS && words.some((word) => word.length >= LONG_WORD), grid.join(" "));
    }
  });

  it("is there even when no good one turns up", () => {
    assert.deepEqual(newGrid(() => 0.9999), Array(16).fill("z"));
  });
});

describe("a hunt", () => {
  it("has the longest word as the best one, and the first of those", () => {
    assert.equal(huntOf(GRID, ["tan", "star", "rate"])?.bestWord, "star");
    assert.deepEqual(huntOf(GRID, []), {words: [], score: 0, bestWord: undefined});
  });

  it("has 90 seconds, whatever the clock does", () => {
    assert.deepEqual([0, 1000, 89_999, 90_000, 500_000, -1000].map((later) => huntMsLeft(5_000_000, 5_000_000 + later)),
      [90_000, 89_000, 1, 0, 0, 90_000]);
  });
});

describe("wording", () => {
  it("is as agreed", () => {
    const {one, two, three} = contract.resultTexts;
    assert.equal(huntResultText(["Ann"], 4200), one);
    assert.equal(huntResultText(["Ann", "Ben"], 4200), two);
    assert.equal(huntResultText(["Ann", "Ben", "Cat"], 900), three);
    assert.equal(huntCardText("Ann"), contract.card.text);
  });
});
