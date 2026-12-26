import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {
  GIVEN_COUNT, isSolvableStepByStep, newSudoku, sudokuCardText, sudokuResultText, sudokuSolveOf, sudokuWinnersOf, timeText,
} from "../src/sudokuMini";

/** Compiled tests run from lib-test/test. */
const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8")).sudokuMini;

const digitsOf = (board: string) => [...board].map(Number);

/** How many solutions a puzzle has, found by trying everything. Written apart from the real code. */
function solutionCount(cells: number[]): number {
  const cell = cells.indexOf(0);
  if (cell < 0) {
    return 1;
  }
  const [row, column] = [Math.floor(cell / 6), cell % 6];
  let count = 0;
  for (let digit = 1; digit <= 6; digit += 1) {
    const clashes = cells.some((other, place) => {
      const [otherRow, otherColumn] = [Math.floor(place / 6), place % 6];
      const sameBox = Math.floor(row / 2) === Math.floor(otherRow / 2) && Math.floor(column / 3) === Math.floor(otherColumn / 3);
      return other === digit && (row === otherRow || column === otherColumn || sameBox);
    });
    if (!clashes) {
      count += solutionCount(cells.map((other, place) => (place === cell ? digit : other)));
    }
  }
  return count;
}

describe("the puzzle of Mini Sudoku", () => {
  it("has exactly one solution, and is solvable without guessing", () => {
    const seen = new Set<string>();
    for (let seed = 0; seed < 200; seed += 1) {
      const {puzzle, solution} = newSudoku(seed * 21_474_836);
      assert.match(solution, /^[1-6]{36}$/);
      assert.equal(solutionCount(digitsOf(puzzle)), 1);
      assert.ok(isSolvableStepByStep(digitsOf(puzzle)));
      assert.equal(digitsOf(puzzle).filter((digit) => digit > 0).length, GIVEN_COUNT);
      assert.ok(digitsOf(puzzle).every((digit, cell) => digit === 0 || digit === Number(solution[cell])));
      for (const unit of [0, 1, 2, 3, 4, 5]) {
        const row = [...solution.slice(unit * 6, unit * 6 + 6)];
        const column = [...solution].filter((_, cell) => cell % 6 === unit);
        const box = [...solution].filter((_, cell) => (
          Math.floor(cell / 12) * 2 + Math.floor((cell % 6) / 3) === unit
        ));
        for (const digits of [row, column, box]) {
          assert.equal(new Set(digits).size, 6);
        }
      }
      seen.add(puzzle);
    }
    assert.equal(seen.size, 200);
  });

  it("is the same for the same seed", () => {
    assert.deepEqual(newSudoku(7), newSudoku(7));
    const {puzzle, solution} = contract.newResults;
    assert.deepEqual(newSudoku(20261225), {puzzle, solution});
  });

  it("isn't solvable step by step with too few digits", () => {
    assert.equal(isSolvableStepByStep(Array(36).fill(0)), false);
  });
});

describe("a solved Mini Sudoku", () => {
  const sudoku = newSudoku(1);

  it("adds 10 seconds for each wrong digit and hint", () => {
    const solve = (mistakes: number, hints: number) => sudokuSolveOf(sudoku, {board: sudoku.solution, mistakes, hints}, 60);
    assert.deepEqual(solve(0, 0), {seconds: 60, mistakes: 0, hints: 0});
    assert.deepEqual(solve(2, 1), {seconds: 90, mistakes: 2, hints: 1});
    // There are only 22 empty cells.
    assert.equal(solve(0, 22)?.seconds, 280);
    assert.equal(solve(0, 23), undefined);
  });

  it("is won by the shortest time", () => {
    assert.deepEqual(sudokuWinnersOf(["ann", "ben", "cat"], {ann: 90, ben: 60, cat: 60}), ["ben", "cat"]);
    // Someone who left no time isn't counted.
    assert.deepEqual(sudokuWinnersOf(["ann", "ben"], {ben: 60}), ["ben"]);
    assert.deepEqual(sudokuWinnersOf([], {}), []);
  });
});

describe("the wording of Mini Sudoku", () => {
  it("tells the time", () => {
    assert.deepEqual([0, 9, 65, 3599, 3600, 86_399].map(timeText), ["0:00", "0:09", "1:05", "59:59", "1:00:00", "23:59:59"]);
  });

  it("says who won", () => {
    const {one, two, three} = contract.resultTexts;
    assert.equal(sudokuResultText(["Ann"], 115), one);
    assert.equal(sudokuResultText(["Ann", "Ben"], 115), two);
    assert.equal(sudokuResultText(["Ann", "Ben", "Cat"], 7209), three);
    assert.equal(sudokuCardText("Ann"), contract.card.text);
  });
});
