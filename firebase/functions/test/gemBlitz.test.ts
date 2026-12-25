import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {resolve} from "node:path";
import {describe, it} from "node:test";
import {
  allowedMoves, cellsOf, COLOR_BOMB, GEM, gemCardText, GemGame, gemResultText, gemScoreOf, isAllowed, MOVES_PER_GAME,
} from "../src/gemBlitz";

/** Games the apps' tests play too. Compiled tests run from lib-test/test. */
const examples = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gemBlitz.json"), "utf8"));
const contract = JSON.parse(readFileSync(resolve(__dirname, "../../../tests/gameContract.json"), "utf8")).gemBlitz;

/** Any three of a color next to each other. */
function hasMatch(board: number[]): boolean {
  return board.some((gem, cell) => gem !== COLOR_BOMB && (
    (cell % 8 < 6 && board[cell + 1] % 8 === gem % 8 && board[cell + 2] % 8 === gem % 8
      && board[cell + 1] !== COLOR_BOMB && board[cell + 2] !== COLOR_BOMB)
    || (cell < 48 && board[cell + 8] % 8 === gem % 8 && board[cell + 16] % 8 === gem % 8
      && board[cell + 8] !== COLOR_BOMB && board[cell + 16] !== COLOR_BOMB)
  ));
}

describe("the board of Gem Blitz", () => {
  it("is the same for the same seed, has no matches and always has a move", () => {
    const boards = new Set<string>();
    for (let seed = 0; seed < 300; seed += 1) {
      const {board} = new GemGame(seed);
      assert.deepEqual(new GemGame(seed).board, board);
      assert.equal(board.length, 64);
      assert.ok(board.every((gem) => gem >= 0 && gem < 6));
      assert.ok(!hasMatch(board));
      assert.ok(allowedMoves(board).length > 0);
      boards.add(board.join());
    }
    assert.equal(boards.size, 300);
  });

  it("gives everyone the same new gems, whatever they play", () => {
    // Different moves that clear three gems each, in the same column from the bottom or in a row.
    const refillsAfter = (choose: (moves: number[]) => number) => {
      const game = new GemGame(5);
      const fallen: number[] = [];
      const random = (game as unknown as {refills: (count: number) => number});
      const original = random.refills;
      random.refills = (count) => {
        const gem = original(count);
        fallen.push(gem);
        return gem;
      };
      for (let turn = 0; turn < 5; turn += 1) {
        game.play(choose(allowedMoves(game.board)));
      }
      return fallen;
    };
    const [first, second] = [refillsAfter((moves) => moves[0]), refillsAfter((moves) => moves[moves.length - 1])];
    const shared = Math.min(first.length, second.length);
    assert.ok(shared >= 15);
    assert.deepEqual(first.slice(0, shared), second.slice(0, shared));
  });
});

describe("a move", () => {
  it("swaps a gem with the one to its right or below it, and never leaves the board", () => {
    assert.deepEqual(cellsOf(0), [0, 1]);
    assert.deepEqual(cellsOf(1), [0, 8]);
    assert.deepEqual(cellsOf(125), undefined);
    for (const move of [-1, 128, 1.5, 14, 112 + 1, NaN]) {
      assert.equal(cellsOf(move), undefined, String(move));
    }
  });

  it("is only allowed with a match or a color bomb, and otherwise changes nothing", () => {
    const board = Array.from({length: 64}, (_, cell) => (cell % 8 + 2 * Math.floor(cell / 8)) % 6);
    assert.deepEqual(allowedMoves(board), []);
    const game = new GemGame(1, [...board]);
    assert.equal(game.play(0), undefined);
    assert.deepEqual([game.board, game.score], [board, 0]);
    assert.ok(isAllowed(Object.assign([...board], {0: COLOR_BOMB}), 0));
  });

  const turn = (about: string) => {
    const {seed, start, move, first} = examples.turns.find((example: {about: string}) => example.about === about);
    assert.ok(!hasMatch(start), about);
    assert.deepEqual(new GemGame(seed, [...start]).play(move)![0], first);
    return first as {cleared: number[]; specials: Array<{cell: number; gem: number}>; points: number};
  };

  it("leaves the special gem of its match where the gem was moved to", () => {
    assert.deepEqual(turn("three in a row"), {cleared: [32, 33, 34], specials: [], points: 60});
    for (const [about, cleared, cell, gem] of [
      ["four in a row leave a gem that clears its row", [32, 33, 34, 35], 34, GEM.clearsRow * 8],
      ["four in a column leave a gem that clears its column", [4, 12, 20, 28], 20, GEM.clearsColumn * 8],
      ["five leave a color bomb", [32, 33, 34, 35, 36], 34, COLOR_BOMB],
      ["an L leaves a bomb", [32, 33, 34, 42, 50], 34, GEM.bomb * 8],
    ] as const) {
      assert.deepEqual(turn(about), {cleared, specials: [{cell, gem}], points: cleared.length * 20}, about);
    }
  });

  it("sets off the special gems it clears", () => {
    const row = [32, 33, 34, 35, 36, 37, 38, 39];
    assert.deepEqual(turn("a gem that clears its row").cleared, row);
    assert.deepEqual(turn("a gem that clears its column").cleared, [0, 8, 16, 24, 32, 33, 34, 40, 48, 56]);
    assert.deepEqual(turn("a bomb clears 3 by 3").cleared, [24, 25, 26, 32, 33, 34, 40, 41, 42]);
    assert.deepEqual(
      turn("a blast sets off another special gem").cleared,
      [...row, 6, 14, 22, 30, 46, 54, 62].sort((first, second) => first - second),
    );
    const caught = turn("a color bomb in a blast clears the most common color").cleared;
    assert.ok(row.every((cell) => caught.includes(cell)));
    assert.ok(caught.length > row.length);
  });

  it("clears a whole color with a color bomb, and the board with two", () => {
    const {start} = examples.turns.find(({about}: {about: string}) => about === "a color bomb clears the color it is swapped with");
    const fives = start.flatMap((gem: number, cell: number) => (gem === 5 ? [cell] : []));
    // The two changed places.
    const expected = [...fives.filter((cell: number) => cell !== 35), 34, 35].sort((first: number, second: number) => first - second);
    assert.deepEqual(turn("a color bomb clears the color it is swapped with").cleared, expected);
    const more = turn("a color bomb sets off special gems of that color").cleared;
    assert.ok([0, 1, 2, 3, 4, 5, 6, 7].every((cell) => more.includes(cell)));
    assert.equal(turn("two color bombs clear everything").points, 64 * 20);
  });
});

describe("a whole game", () => {
  it("goes like the examples, move by move", () => {
    for (const {seed, start, moves, turns} of examples.games) {
      const game = new GemGame(seed);
      assert.deepEqual(game.board, start);
      moves.forEach((move: number, index: number) => {
        const steps = game.play(move)!;
        assert.deepEqual({score: game.score, cascades: steps.length, board: game.board}, turns[index], `${seed}, move ${index}`);
        // Every round in a row counts once more.
        steps.forEach(({points, cleared}, round) => assert.equal(points, cleared.length * 20 * (round + 1)));
        assert.ok(!hasMatch(game.board));
      });
      assert.equal(gemScoreOf(seed, moves), turns[turns.length - 1].score);
    }
    for (const {seed, start, move, score, board} of examples.turns) {
      const game = new GemGame(seed, [...start]);
      game.play(move);
      assert.deepEqual([game.score, game.board], [score, board]);
    }
  });

  it("deals the same gems again when no move is left", () => {
    const [{seed, start, moves, turns}] = examples.reshuffles;
    const game = new GemGame(seed, [...start]);
    moves.forEach((move: number, index: number) => {
      game.play(move);
      if (index === 0) {
        assert.ok(game.wasReshuffled);
      }
      assert.deepEqual([game.score, game.board], [turns[index].score, turns[index].board]);
      assert.ok(!hasMatch(game.board));
      assert.ok(allowedMoves(game.board).length > 0);
    });
  });

  it("has a score only with 20 moves that were all allowed", () => {
    const {seed, moves, start} = examples.games[0];
    const refused = Array.from({length: 128}, (_, move) => move).find((move) => !isAllowed(start, move));
    for (const wrong of [
      undefined, "moves", [], moves.slice(1), [...moves, moves[0]], [refused, ...moves.slice(1)],
      [...moves.slice(0, 19), 500], [...moves.slice(0, 19), "1"], [...moves.slice(0, 19), null],
    ]) {
      assert.equal(gemScoreOf(seed, wrong), undefined);
    }
    assert.equal(moves.length, MOVES_PER_GAME);
  });
});

describe("the words of Gem Blitz", () => {
  it("are exactly these", () => {
    const {one, two, three} = contract.resultTexts;
    assert.equal(gemResultText(["Ann"], 4520), one);
    assert.equal(gemResultText(["Ann", "Ben"], 4520), two);
    assert.equal(gemResultText(["Ann", "Ben", "Cat"], 980), three);
    assert.equal(gemCardText("Ann"), contract.card.text);
  });
});
