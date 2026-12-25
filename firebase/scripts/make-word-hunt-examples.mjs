// Writes firebase/tests/wordHunt.json: grids of Word Hunt with every word in them, as the server
// finds them. The tests of the functions and of the apps look for the same ones. Run it after
// changing the dictionary, functions/words/wordHunt.txt:
//   npm --prefix functions run build && node scripts/make-word-hunt-examples.mjs
import {writeFileSync} from "node:fs";
import {createRequire} from "node:module";

const {pointsFor, wordsIn} = createRequire(new URL("../functions/package.json", import.meta.url))("./lib/wordHunt.js");

const GRIDS = [
  "s t a r e l i n d qu o g e a r t",
  "r e t s i qu a l n u i o g e d r",
  // Tiles used twice would give many more.
  "s e s s e t e s s e s e t s e t",
  // Nothing to find.
  "b c d f g h j k l m n p r s t v",
];
const grids = GRIDS.map((tiles) => {
  const grid = tiles.split(" ");
  const words = wordsIn(grid);
  return {grid, words, points: words.reduce((sum, word) => sum + pointsFor(word), 0)};
});
const lines = grids.map((example) => `    ${JSON.stringify(example)}`);
writeFileSync(new URL("../tests/wordHunt.json", import.meta.url), `{
  "about": "Made by firebase/scripts/make-word-hunt-examples.mjs. Each grid has every word in it, in the order of the dictionary, and what they are worth together.",
  "grids": [
${lines.join(",\n")}
  ]
}
`);
