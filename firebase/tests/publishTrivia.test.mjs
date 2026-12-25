// Runs firebase/scripts/publish-trivia.mjs with made-up questions, on the Firestore emulator:
//   firebase emulators:exec --only firestore --project demo-circumvent "npm run test:publish-trivia"
import assert from "node:assert/strict";
import {execFile} from "node:child_process";
import {createServer} from "node:http";
import {mkdtempSync, rmSync, symlinkSync, writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {after, beforeEach, test} from "node:test";
import {fileURLToPath} from "node:url";

const project = "demo-publish-trivia";
const host = process.env.FIRESTORE_EMULATOR_HOST;
assert.ok(host, "Run this with the Firestore emulator.");
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const script = fileURLToPath(new URL("../scripts/publish-trivia.mjs", import.meta.url));
const folder = mkdtempSync(join(tmpdir(), "publish-trivia-"));
after(() => rmSync(folder, {recursive: true}));

const TOPICS = ["animals-nature", "food", "places", "history", "science-space", "sports", "movies-music", "books-words"];

const DIFFICULTIES = ["easy", "medium", "hard"];

const question = (number, changes = {}) => ({
  id: `placeholder-${number}`,
  topic: TOPICS[number % TOPICS.length],
  difficulty: DIFFICULTIES[number % DIFFICULTIES.length],
  text: `Placeholder question ${number}`,
  choices: ["Choice A", "Choice B", "Choice C", "Choice D"],
  answer: number % 4,
  ...changes,
});
/** 33 are 11 of each difficulty. */
const bank = (count = 33) => Array.from({length: count}, (_, index) => question(index + 1));

function save(content, name = "questions.json") {
  const path = join(folder, name);
  writeFileSync(path, typeof content === "string" ? content : JSON.stringify(content));
  return path;
}

/** Runs the script, and checks every time that it prints no question or choice. */
async function run(path, {apply = false, env = {}} = {}) {
  const params = [script, path, "--project", project, ...(apply ? ["--apply"] : [])];
  const result = await new Promise((resolve) => {
    execFile(process.execPath, params, {env: {...process.env, ...env}}, (error, stdout, stderr) =>
      resolve({code: error?.code ?? 0, output: stdout + stderr}));
  });
  assert.doesNotMatch(result.output, /placeholder question|choice [a-e]\b/i);
  return result;
}

async function documents(path) {
  const response = await fetch(`${root}/${path}?pageSize=300`, {headers: {Authorization: "Bearer owner"}});
  if (response.status === 404) return undefined;
  assert.ok(response.ok);
  return response.json();
}
const storedQuestions = async () => new Map(((await documents("triviaQuestions")).documents ?? [])
  .map((doc) => [doc.name.split("/").pop(), doc.fields]));
const storedLists = async () => {
  const fields = (await documents("config/trivia"))?.fields;
  return fields && Object.fromEntries(Object.entries(fields)
    .map(([name, list]) => [name, list.arrayValue.values.map((value) => value.stringValue)]));
};
const storedCounts = async () => (await documents("gameStatus/trivia"))?.fields;
const countsOf = (easy, medium, hard) => ({
  easy: {integerValue: String(easy)}, medium: {integerValue: String(medium)}, hard: {integerValue: String(hard)},
});
const listsOf = (questions) => Object.fromEntries(DIFFICULTIES.map((difficulty) => (
  [difficulty, questions.filter((item) => item.difficulty === difficulty).map(({id}) => id)]
)));

beforeEach(async () => {
  const response = await fetch(`http://${host}/emulator/v1/projects/${project}/databases/(default)/documents`, {method: "DELETE"});
  assert.ok(response.ok);
});

test("shows what would change, and writes nothing without --apply", async () => {
  const {code, output} = await run(save({questions: bank()}));
  assert.equal(code, 0);
  assert.match(output, /^33 questions$/m);
  assert.match(output, /^ {2}food: 5$/m);
  assert.match(output, /^ {2}animals-nature: 4$/m);
  for (const difficulty of DIFFICULTIES) {
    assert.match(output, new RegExp(`^ {2}${difficulty}: 11$`, "m"));
  }
  assert.match(output, /^Add placeholder-1 \(food\)$/m);
  assert.match(output, /^33 to add, 0 to change, 0 to move, 0 to remove\.$/m);
  assert.match(output, /Nothing was changed/);
  assert.equal((await storedQuestions()).size, 0);
  assert.equal(await storedLists(), undefined);
  assert.equal(await storedCounts(), undefined);
});

test("writes the questions and the lists, and has nothing to do the second time", async () => {
  const path = save({questions: bank()});
  assert.equal((await run(path, {apply: true})).code, 0);
  const stored = await storedQuestions();
  assert.equal(stored.size, 33);
  // Without the topic, which only the check needs, and the difficulty, which the lists have.
  assert.deepEqual(stored.get("placeholder-3"), {
    text: {stringValue: "Placeholder question 3"},
    choices: {arrayValue: {values: ["Choice A", "Choice B", "Choice C", "Choice D"].map((stringValue) => ({stringValue}))}},
    answer: {integerValue: "3"},
  });
  assert.deepEqual(await storedLists(), listsOf(bank()));
  // Only the counts, because every app can read this.
  assert.deepEqual(await storedCounts(), countsOf(11, 11, 11));

  for (const apply of [false, true]) {
    const {output} = await run(path, {apply});
    assert.match(output, /^No changes\.$/m);
  }
});

test("adds, changes and removes questions", async () => {
  await run(save({questions: bank()}), {apply: true});
  const next = [...bank(32), question(34)];
  next[4] = question(5, {answer: 0});
  const path = save({questions: next});

  const {output} = await run(path);
  assert.match(output, /^Add placeholder-34 /m);
  assert.match(output, /^Change placeholder-5 /m);
  assert.match(output, /^Remove placeholder-33$/m);
  assert.match(output, /^1 to add, 1 to change, 0 to move, 1 to remove\.$/m);
  assert.ok((await storedQuestions()).has("placeholder-33"));

  await run(path, {apply: true});
  const stored = await storedQuestions();
  assert.deepEqual([...stored.keys()].sort(), next.map(({id}) => id).sort());
  assert.equal(stored.get("placeholder-5").answer.integerValue, "0");
  assert.deepEqual(await storedLists(), listsOf(next));
});

test("moves a question to another difficulty", async () => {
  await run(save({questions: bank()}), {apply: true});
  const next = bank();
  next[0] = question(1, {difficulty: "hard"});
  const path = save({questions: next});

  const {output} = await run(path);
  assert.match(output, /^Move placeholder-1 from medium to hard$/m);
  assert.match(output, /^0 to add, 0 to change, 1 to move, 0 to remove\.$/m);
  assert.match(output, /Nothing was changed/);
  assert.deepEqual(await storedLists(), listsOf(bank()));

  await run(path, {apply: true});
  assert.deepEqual(await storedLists(), listsOf(next));
  assert.deepEqual(await storedCounts(), countsOf(11, 10, 12));
  assert.match((await run(path)).output, /^No changes\.$/m);
});

test("adds the counts when the questions were loaded before there were any", async () => {
  const path = save({questions: bank()});
  await run(path, {apply: true});
  const response = await fetch(`${root}/gameStatus/trivia`, {method: "DELETE", headers: {Authorization: "Bearer owner"}});
  assert.ok(response.ok);

  const {output} = await run(path);
  assert.match(output, /^0 to add, 0 to change, 0 to move, 0 to remove\.$/m);
  assert.match(output, /^Update the counts that apps see\.$/m);
  assert.match(output, /Nothing was changed/);
  assert.equal(await storedCounts(), undefined);

  await run(path, {apply: true});
  assert.deepEqual(await storedCounts(), countsOf(11, 11, 11));
  assert.match((await run(path)).output, /^No changes\.$/m);
});

test("handles more questions than fit in one page", async () => {
  const path = save({questions: bank(310)});
  await run(path, {apply: true});
  assert.match((await run(path)).output, /^No changes\.$/m);
});

test("refuses a file inside the repo, also through a link", async () => {
  // Any file in the repo: where it is gets checked before what is in it.
  const inside = fileURLToPath(new URL("gameContract.json", import.meta.url));
  const link = join(folder, "link.json");
  symlinkSync(inside, link);
  const linkedFolder = join(folder, "linked");
  symlinkSync(fileURLToPath(new URL(".", import.meta.url)), linkedFolder);
  for (const path of [inside, link, join(linkedFolder, "gameContract.json")]) {
    const {code, output} = await run(path, {apply: true});
    assert.equal(code, 1);
    assert.match(output, /inside the repo/);
  }
});

const refusals = {
  "three choices": [{choices: ["Choice A", "Choice B", "Choice C"]}, /placeholder-2 needs exactly four choices/],
  "five choices": [{choices: ["Choice A", "Choice B", "Choice C", "Choice D", "Choice E"]}, /placeholder-2 needs exactly four choices/],
  "an empty choice": [{choices: ["Choice A", "Choice B", "Choice C", " "]}, /placeholder-2 needs exactly four choices/],
  "two equal choices": [{choices: ["Choice A", " choice  a", "Choice C", "Choice D"]}, /placeholder-2 has two choices that are the same/],
  "no right answer": [{answer: undefined}, /placeholder-2 needs exactly one right answer/],
  "two right answers": [{answer: [0, 1]}, /placeholder-2 needs exactly one right answer/],
  "a right answer that isn't there": [{answer: 4}, /placeholder-2 needs exactly one right answer/],
  "a repeated id": [{id: "placeholder-1"}, /placeholder-1 is in the file more than once/],
  "an id that isn't one": [{id: "Placeholder question 2"}, /Question 2 in the file needs an id/],
  "an unknown topic": [{topic: "Placeholder question topic"}, /placeholder-2 has an unknown topic/],
  "no difficulty": [{difficulty: undefined}, /placeholder-2 needs a difficulty: easy, medium or hard/],
  "an unknown difficulty": [{difficulty: "Placeholder question"}, /placeholder-2 needs a difficulty: easy, medium or hard/],
  "a level instead of a difficulty": [{difficulty: "mixed"}, /placeholder-2 needs a difficulty: easy, medium or hard/],
  "no text": [{text: ""}, /placeholder-2 has no question text/],
  "an unknown field": [{note: "Placeholder question note"}, /placeholder-2 has a field that isn't known/],
};
for (const [name, [changes, message]] of Object.entries(refusals)) {
  test(`refuses ${name} before writing anything`, async () => {
    const questions = bank();
    questions[1] = question(2, changes);
    // Nothing listens there, so it would fail differently if it called the server first.
    const {code, output} = await run(save({questions}), {apply: true, env: {FIRESTORE_EMULATOR_HOST: "127.0.0.1:1"}});
    assert.equal(code, 1);
    assert.match(output, message);
    assert.match(output, /Nothing was changed/);
  });
}

test("refuses fewer than 10 questions of one difficulty before writing anything", async () => {
  const {code, output} = await run(save({questions: bank(29)}), {apply: true, env: {FIRESTORE_EMULATOR_HOST: "127.0.0.1:1"}});
  assert.equal(code, 1);
  assert.equal(output, "A game needs 10 easy questions, and the file has 9.\nNothing was changed.\n");
});

test("doesn't say it's done when there is no database", async () => {
  const server = createServer((_, response) => response.writeHead(404, {"Content-Type": "application/json"}).end("{}"));
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    const env = {FIRESTORE_EMULATOR_HOST: `127.0.0.1:${server.address().port}`};
    const {code, output} = await run(save({questions: bank()}), {apply: true, env});
    assert.equal(code, 1);
    assert.match(output, /PATCH .* failed: 404/);
    assert.doesNotMatch(output, /Done/);
  } finally {
    server.closeAllConnections();
    server.close();
  }
});

test("refuses files it can't use without quoting them", async () => {
  for (const content of ["{\"questions\": [Placeholder question 1", "Placeholder question 1", {}]) {
    const {code} = await run(save(content), {apply: true});
    assert.equal(code, 1);
  }
  assert.equal((await run(join(folder, "missing.json"))).code, 1);
  assert.equal((await storedQuestions()).size, 0);
});
