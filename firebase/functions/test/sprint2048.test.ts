import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {
  canSlide, MAX_SPRINT_MOVES, SPRINT_MS, sprintCardText, SprintGame, sprintMsLeft, sprintOf, sprintResultText,
} from "../src/sprint2048";

/** Games the apps' tests play too. Compiled tests run from lib-test/test. */
const examples = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/sprint2048.json"), "utf8"));
const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8")).sprint2048;

const sum = (board: number[]) => board.reduce((total, tile) => total + tile, 0);

describe("a game of 2048 Sprint", () => {
  it("starts with two tiles, the same for the same seed", () => {
    const boards = new Set<string>();
    for (let seed = 0; seed < 300; seed += 1) {
      const {board, score} = new SprintGame(seed);
      assert.deepEqual(new SprintGame(seed).board, board);
      assert.equal(board.length, 16);
      const tiles = board.filter((tile) => tile > 0);
      assert.equal(tiles.length, 2);
      assert.ok(tiles.every((tile) => tile === 2 || tile === 4));
      assert.equal(score, 0);
      boards.add(board.join());
    }
    assert.ok(boards.size > 150);
  });

  it("brings everyone the same new tiles, whatever they play", () => {
    const tilesOf = (order: number[]) => {
      const game = new SprintGame(5);
      return Array.from({length: 40}, () => {
        const before = sum(game.board);
        assert.ok(order.some((move) => game.play(move)));
        // Merging keeps the sum, so what is added is the new tile.
        return sum(game.board) - before;
      });
    };
    const tiles = tilesOf([2, 3, 1, 0]);
    assert.deepEqual(tilesOf([0, 1, 3, 2]), tiles);
    assert.deepEqual(new Set(tiles), new Set([2, 4]));
  });

  it("plays the examples", () => {
    for (const {seed, start, moves, turns, score, topTile} of examples.games) {
      const game = new SprintGame(seed);
      assert.deepEqual(game.board, start);
      moves.forEach((move: number, turn: number) => {
        assert.ok(!game.isOver);
        assert.ok(game.play(move));
        assert.deepEqual({score: game.score, board: game.board}, turns[turn]);
      });
      assert.ok(game.isOver);
      assert.deepEqual(sprintOf(seed, moves), {score, topTile});
    }
    for (const {about, seed, start, move, score, board} of examples.singles) {
      const game = new SprintGame(seed, [...start]);
      assert.ok(game.play(move), about);
      assert.deepEqual([game.score, game.board], [score, board], about);
    }
  });

  it("changes nothing with a move that does nothing", () => {
    const board = [2, 4, 0, 0, ...Array(12).fill(0)];
    const game = new SprintGame(1, [...board]);
    for (const move of [0, 3, -1, 4, 1.5, NaN]) {
      assert.equal(game.play(move), false, String(move));
      assert.ok(!canSlide(board, move));
    }
    assert.deepEqual([game.board, game.score, game.moveCount], [board, 0, 0]);
    // The new tile is still the first one.
    const other = new SprintGame(1, [...board]);
    game.play(1);
    other.play(1);
    assert.deepEqual(game.board, other.board);
  });

  it("is over when the board is full and nothing merges", () => {
    const full = [2, 4, 2, 4, 4, 2, 4, 2, 2, 4, 2, 4, 4, 2, 4, 2];
    assert.ok(new SprintGame(1, full).isOver);
    assert.ok(!new SprintGame(1, [2, 2, ...full.slice(2)]).isOver);
  });
});

describe("the moves someone sends", () => {
  const {moves} = contract.submitGame.request;
  const {seed} = contract.newResults;

  it("may stop at any time, also before the first one", () => {
    const {board} = new SprintGame(seed);
    assert.deepEqual(sprintOf(seed, []), {score: 0, topTile: Math.max(...board)});
    assert.equal(sprintOf(seed, moves)?.score, contract.submitGame.request.score);
    assert.ok(sprintOf(seed, moves.slice(0, 7)));
  });

  it("have to fit the game", () => {
    const {seed: other, moves: whole} = examples.games[0];
    for (const wrong of [undefined, "0123", [4], ["0"], [null], [...whole, 0], Array(MAX_SPRINT_MOVES + 1).fill(0), Array(50).fill(0)]) {
      assert.equal(sprintOf(other, wrong), undefined);
    }
  });
});

describe("the time of 2048 Sprint", () => {
  it("runs on from the start and never goes past its ends", () => {
    assert.equal(sprintMsLeft(1000, 1000), SPRINT_MS);
    assert.equal(sprintMsLeft(1000, 61_000), 120_000);
    assert.equal(sprintMsLeft(1000, 1_000_000), 0);
    assert.equal(sprintMsLeft(1000, 500), SPRINT_MS);
  });
});

describe("the words of 2048 Sprint", () => {
  it("are the agreed ones", () => {
    const {one, two, three} = contract.resultTexts;
    assert.equal(sprintResultText(["Ann"], 4520), one);
    assert.equal(sprintResultText(["Ann", "Ben"], 4520), two);
    assert.equal(sprintResultText(["Ann", "Ben", "Cat"], 980), three);
    assert.equal(sprintCardText("Ann"), contract.card.text);
  });
});
