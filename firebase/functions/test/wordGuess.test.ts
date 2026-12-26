import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {isDone, isSolved, isWord, marksFor, wordCardText, wordResultText, wordWinnersOf} from "../src/wordGuess";
import {ANSWERS, OTHER_GUESSES} from "../src/wordGuessWords";

/** Made-up examples the apps' tests use too. Compiled tests run from lib-test/test. */
const contract = JSON.parse(
  readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8"),
).wordGuess;

describe("judging a guess", () => {
  it("marks repeated letters only as often as the word has them", () => {
    for (const {word, guess, marks} of contract.marks) {
      assert.equal(marksFor(guess, word), marks, `${guess} for ${word}`);
    }
  });

  it("is done with the word or the sixth guess", () => {
    const miss = "aaaaa";
    assert.equal(isDone([]), false);
    assert.equal(isDone(Array(5).fill(miss)), false);
    assert.equal(isDone(Array(6).fill(miss)), true);
    assert.equal(isDone([miss, "ccccc"]), true);
    assert.equal(isSolved(Array(6).fill(miss)), false);
    assert.equal(isSolved([...Array(5).fill(miss), "ccccc"]), true);
  });
});

describe("the dictionary", () => {
  it("has five lowercase letters everywhere and no word twice", () => {
    const all = [...ANSWERS, ...OTHER_GUESSES];
    assert.deepEqual(all.filter((word) => !/^[a-z]{5}$/.test(word)), []);
    assert.equal(new Set(all).size, all.length);
    assert.ok(ANSWERS.length > 1000);
    assert.ok(OTHER_GUESSES.length > 5000);
  });

  it("takes answers and rarer words, and nothing made up", () => {
    for (const word of ["apple", "crane", "aahed", "words", "adieu"]) {
      assert.ok(isWord(word), word);
    }
    for (const word of ["zzzzz", "aplep", ""]) {
      assert.ok(!isWord(word), word);
    }
  });
});

describe("winners and wording", () => {
  const solvedIn = (count: number) => [...Array<string>(count - 1).fill("aaaaa"), "ccccc"];

  it("gives the win to the fewest guesses, shares a tie, and needs the word", () => {
    const patterns = {ann: solvedIn(4), ben: solvedIn(3), cat: solvedIn(3), dan: Array<string>(6).fill("aaaaa"), eve: solvedIn(6)};
    assert.deepEqual(wordWinnersOf(["dan", "cat", "ann", "ben"], patterns), ["cat", "ben"]);
    assert.deepEqual(wordWinnersOf(["dan", "eve"], patterns), ["eve"]);
    assert.deepEqual(wordWinnersOf(["dan"], patterns), []);
    assert.deepEqual(wordWinnersOf(["gone"], patterns), []);
    assert.deepEqual(wordWinnersOf([], {}), []);
  });

  it("uses the exact words", () => {
    const texts = contract.resultTexts;
    assert.equal(wordResultText(["Ann"], 1), texts.oneGuess);
    assert.equal(wordResultText(["Ann"], 3), texts.one);
    assert.equal(wordResultText(["Ann", "Ben"], 3), texts.two);
    assert.equal(wordResultText(["Ann", "Ben", "Cat"], 3), texts.three);
    assert.equal(wordResultText([], 0), texts.nobody);
    assert.equal(wordResultText([""], 3), "Someone won Daily Word in 3 guesses");
    assert.equal(wordCardText("Ann"), contract.card.text);
  });
});
