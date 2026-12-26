// Writes firebase/tests/sprint2048.json: games of 2048 Sprint, as the server plays them. The
// tests of the functions and of the apps play the same ones. Run it only after changing the rules
// in functions/src/sprint2048.ts, which breaks games that are going on and apps that are out:
//   npm --prefix functions run build && node scripts/make-sprint-2048-examples.mjs
import {writeFileSync} from "node:fs";
import {createRequire} from "node:module";

const functionsRequire = createRequire(new URL("../functions/package.json", import.meta.url));
const {canSlide, SprintGame} = functionsRequire("./lib/sprint2048.js");
const {randomFrom} = functionsRequire("./lib/gemBlitz.js");

const allowed = (board) => [0, 1, 2, 3].filter((move) => canSlide(board, move));

/** Plays until no move is left. `order` says which moves to prefer; without it they are random. */
function gameFrom(seed, order) {
  const random = randomFrom(seed + 1);
  const game = new SprintGame(seed);
  const start = [...game.board];
  const moves = [];
  const turns = [];
  while (!game.isOver) {
    const can = allowed(game.board);
    const move = order ? order.find((each) => can.includes(each)) : can[random(can.length)];
    game.play(move);
    moves.push(move);
    turns.push({score: game.score, board: [...game.board]});
  }
  return {seed, start, moves, turns, score: game.score, topTile: game.topTile};
}

/** Single moves, one for every rule. */
const TURNS = [
  ["tiles slide up", [0, 0, 0, 0, 2, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 8], 0],
  ["tiles slide right", [2, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 8, 16, 0, 0], 1],
  ["tiles slide down", [2, 0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 8, 0], 2],
  ["tiles slide left", [0, 0, 0, 2, 0, 0, 4, 0, 0, 0, 0, 0, 0, 8, 0, 16], 3],
  ["two alike merge, also with a gap between them", [2, 0, 0, 2, 4, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 3],
  ["of three alike, the two nearest to the side merge", [2, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 1],
  ["four alike make two tiles", [4, 0, 0, 0, 4, 0, 0, 0, 4, 0, 0, 0, 4, 0, 0, 0], 0],
  ["a merged tile doesn't merge again", [4, 2, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0], 3],
  ["a full board can still merge", [2, 2, 4, 8, 4, 8, 16, 32, 2, 4, 8, 16, 4, 8, 16, 32], 3],
];
const singles = TURNS.map(([about, start, move], index) => {
  const seed = index + 1;
  const game = new SprintGame(seed, [...start]);
  if (!game.play(move)) throw new Error(about);
  return {about, seed, start, move, score: game.score, board: game.board};
});

const games = [gameFrom(1), gameFrom(2 ** 31), gameFrom(2 ** 32 - 1), gameFrom(20261225, [2, 3, 1, 0])];
const flat = (value) => JSON.stringify(value);
const text = (game) => `    {
      "seed": ${game.seed},
      "start": ${flat(game.start)},
      "moves": ${flat(game.moves)},
      "score": ${game.score},
      "topTile": ${game.topTile},
      "turns": [
${game.turns.map((turn) => `        ${flat(turn)}`).join(",\n")}
      ]
    }`;
writeFileSync(new URL("../tests/sprint2048.json", import.meta.url), `{
  "about": "Games of 2048 Sprint until no move is left, made by scripts/make-sprint-2048-examples.mjs. Boards are 16 tiles row by row from the top left, 0 for an empty place. A move is the side the tiles slide to: 0 up, 1 right, 2 down, 3 left. Each turn has the score and the board after that move, with the new tile. In singles a game with that seed begins with the given board, so without its own two first tiles; the new tile is the first thing its random numbers are used for.",
  "games": [
${games.map(text).join(",\n")}
  ],
  "singles": [
${singles.map((turn) => `    ${flat(turn)}`).join(",\n")}
  ]
}
`);
