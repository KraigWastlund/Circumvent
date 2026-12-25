// Writes firebase/tests/gemBlitz.json: whole games of Gem Blitz, as the server plays them. The
// tests of the functions and of the apps play the same ones. Run it only after changing the rules
// in functions/src/gemBlitz.ts, which breaks games that are going on and apps that are out:
//   npm --prefix functions run build && node scripts/make-gem-blitz-examples.mjs
import {writeFileSync} from "node:fs";
import {createRequire} from "node:module";

const {allowedMoves, GemGame, MOVES_PER_GAME, randomFrom} =
  createRequire(new URL("../functions/package.json", import.meta.url))("./lib/gemBlitz.js");

const specialsOf = (board) => board.map((gem) => Math.floor(gem / 8));

/** `choose` picks one of the allowed moves. */
function gameFrom(seed, choose, startingBoard) {
  const game = new GemGame(seed, startingBoard && [...startingBoard]);
  const start = [...game.board];
  const moves = [];
  const turns = [];
  for (let turn = 0; turn < MOVES_PER_GAME; turn += 1) {
    const move = choose(game, allowedMoves(game.board));
    moves.push(move);
    const steps = game.play(move);
    turns.push({score: game.score, cascades: steps.length, board: [...game.board]});
  }
  return {seed, start, moves, turns};
}

/** Prefers moves with special gems in them, so the examples have plenty of blasts. */
function chooser(seed) {
  const random = randomFrom(seed);
  return (game, moves) => {
    const gain = (move) => {
      const copy = new GemGame(0, [...game.board]);
      const [first] = copy.play(move);
      return first.points + first.specials.length * 500;
    };
    const best = Math.max(...moves.map(gain));
    const good = random(3) > 0 ? moves.filter((move) => gain(move) === best) : moves;
    return good[random(good.length)];
  };
}

const stripes = () => Array.from({length: 64}, (_, cell) => (cell % 8 + 2 * Math.floor(cell / 8)) % 6);

/** Single moves, one for every rule. `gems` go on top of the stripes. */
const THREE = {32: 0, 33: 0, 26: 0};
const TURNS = [
  ["three in a row", THREE, 53],
  ["four in a row leave a gem that clears its row", {...THREE, 35: 0, 36: 1}, 53],
  ["four in a column leave a gem that clears its column", {4: 0, 28: 0, 19: 0, 36: 1}, 38],
  ["five leave a color bomb", {...THREE, 35: 0}, 53],
  ["an L leaves a bomb", {32: 0, 33: 0, 50: 0, 35: 0}, 68],
  ["a gem that clears its row", {...THREE, 32: 8}, 53],
  ["a gem that clears its column", {...THREE, 32: 16}, 53],
  ["a bomb clears 3 by 3", {...THREE, 33: 24}, 53],
  ["a blast sets off another special gem", {...THREE, 32: 8, 38: 18}, 53],
  ["a color bomb in a blast clears the most common color", {...THREE, 32: 8, 38: 32}, 53],
  ["a color bomb clears the color it is swapped with", {34: 32}, 68],
  ["a color bomb sets off special gems of that color", {34: 32, 5: 13}, 68],
  ["two color bombs clear everything", {34: 32, 35: 32}, 68],
];
const singles = TURNS.map(([about, gems, move], index) => {
  const seed = index + 1;
  const start = Object.assign(stripes(), gems);
  const game = new GemGame(seed, [...start]);
  const [first] = game.play(move);
  return {about, seed, start, move, first, score: game.score, board: game.board};
});

/** No matches, and a move after which there is none: the board is dealt again. */
function nearlyStuck() {
  for (let seed = 1; ; seed += 1) {
    const random = randomFrom(seed);
    // Diagonal stripes of all six colors have no moves. Two other gems can make one.
    const board = stripes();
    board[random(64)] = random(6);
    board[random(64)] = random(6);
    const moves = allowedMoves(board);
    for (const move of moves) {
      const game = new GemGame(seed, [...board]);
      const steps = game.play(move);
      if (steps.length === 1 && game.wasReshuffled) {
        return {seed, board, move};
      }
    }
  }
}

const games = [1, 20261225, 2 ** 31, 2 ** 32 - 1, 777, 4242].map((seed) => gameFrom(seed, chooser(seed)));
const stuck = nearlyStuck();
let isFirst = true;
const pick = chooser(9);
const reshuffle = gameFrom(stuck.seed, (game, moves) => {
  const move = isFirst ? stuck.move : pick(game, moves);
  isFirst = false;
  return move;
}, stuck.board);

const seen = new Set(games.flatMap(({turns}) => turns.flatMap(({board}) => specialsOf(board))));
if (seen.size !== 5) throw new Error("Not every special gem is in the examples.");
const flat = (value) => JSON.stringify(value);
const text = (game) => `    {
      "seed": ${game.seed},
      "start": ${flat(game.start)},
      "moves": ${flat(game.moves)},
      "turns": [
${game.turns.map((turn) => `        ${flat(turn)}`).join(",\n")}
      ]
    }`;
writeFileSync(new URL("../tests/gemBlitz.json", import.meta.url), `{
  "about": "Whole games of Gem Blitz, made by scripts/make-gem-blitz-examples.mjs. Boards are 64 gems row by row: color (0 to 5) plus 8 times what it does (1 clears its row, 2 its column, 3 is a bomb, 32 is a color bomb). A move is twice the left or upper cell, plus 1 when it is swapped with the one below. Each turn has the score, board and number of rounds of clearing after that move. The game in reshuffles starts from the given board instead of the seed's own, and its first move leaves none, so the board is dealt again. The turns are single moves from a given board; first is their first round of clearing.",
  "games": [
${games.map(text).join(",\n")}
  ],
  "turns": [
${singles.map((turn) => `    ${flat(turn)}`).join(",\n")}
  ],
  "reshuffles": [
${text(reshuffle)}
  ]
}
`);
