// Loads the questions for Trivia from a file that isn't in this repo, because the repo is public
// and people could look up the answers. To add, change or remove questions, change the file and
// run this again. Games that are being played keep the questions they started with.
//
// The file:
//   {"questions": [{"id": "food-01", "topic": "food", "text": "…", "choices": ["…", "…", "…", "…"], "answer": 2}]}
// "answer" is the position of the right choice, counted from 0. See TOPICS below for the topics.
//
//   node firebase/scripts/publish-trivia.mjs <file> --project circumvent-ktw            (shows what would change)
//   node firebase/scripts/publish-trivia.mjs <file> --project circumvent-ktw --apply
//
// Checks the whole file first, and prints only ids and topics, never a question or an answer.
//
// Signs in with `gcloud auth print-access-token`. With FIRESTORE_EMULATOR_HOST set it uses the
// emulator instead.
import {execFileSync} from "node:child_process";
import {readFileSync, realpathSync} from "node:fs";
import {relative, isAbsolute, sep} from "node:path";
import {fileURLToPath} from "node:url";

const TOPICS = [
  "animals-nature", "food", "places", "history", "science-space", "sports", "movies-music", "books-words",
];
const FIELDS = ["id", "topic", "text", "choices", "answer"];
const QUESTIONS_PER_GAME = 10;

function stop(...lines) {
  for (const line of lines) console.error(line);
  process.exit(1);
}

const args = process.argv.slice(2);
const projectAt = args.indexOf("--project");
const project = projectAt < 0 ? undefined : args[projectAt + 1];
const apply = args.includes("--apply");
const files = args.filter((arg, index) => !arg.startsWith("--") && (projectAt < 0 || index !== projectAt + 1));
if (files.length !== 1 || !project || project.startsWith("--")) {
  stop("Usage: node publish-trivia.mjs <file> --project <id> [--apply]");
}

// MARK: Checking the file

function readQuestions(path) {
  let file;
  try {
    // Follows links, so a link outside the repo to a file inside it is found too.
    file = realpathSync.native(path);
  } catch {
    stop("There is no such file.");
  }
  const repo = realpathSync.native(fileURLToPath(new URL("../../", import.meta.url)));
  const fromRepo = relative(repo, file);
  if (!isAbsolute(fromRepo) && fromRepo !== ".." && !fromRepo.startsWith(`..${sep}`)) {
    stop("That file is inside the repo, which is public. Keep the questions somewhere else.");
  }
  let content;
  try {
    content = JSON.parse(readFileSync(file, "utf8"));
  } catch {
    // Not the error itself: it quotes the file.
    stop("That file can't be read as JSON.");
  }
  if (!Array.isArray(content?.questions)) stop("The file needs a list called \"questions\".");
  return content.questions;
}

const isText = (value) => typeof value === "string" && value.trim() !== "";
const comparable = (choice) => choice.normalize("NFKC").toLowerCase().replace(/\s+/g, "");

function problemWith(question) {
  if (Object.keys(question).some((key) => !FIELDS.includes(key))) return "has a field that isn't known";
  if (!TOPICS.includes(question.topic)) return "has an unknown topic";
  if (!isText(question.text)) return "has no question text";
  const {choices, answer} = question;
  if (!Array.isArray(choices) || choices.length !== 4 || !choices.every(isText)) return "needs exactly four choices";
  if (new Set(choices.map(comparable)).size !== 4) return "has two choices that are the same";
  if (!Number.isInteger(answer) || answer < 0 || answer > 3) return "needs exactly one right answer, from 0 to 3";
  return undefined;
}

function check(questions) {
  const problems = [];
  const ids = new Set();
  questions.forEach((question, index) => {
    const id = question?.id;
    if (typeof id !== "string" || !/^[a-z0-9-]{1,40}$/.test(id)) {
      // Not the id itself: it could be anything.
      problems.push(`Question ${index + 1} in the file needs an id of up to 40 lowercase letters, digits and hyphens.`);
      return;
    }
    if (ids.has(id)) problems.push(`${id} is in the file more than once.`);
    ids.add(id);
    const problem = problemWith(question);
    if (problem) problems.push(`${id} ${problem}.`);
  });
  if (questions.length < QUESTIONS_PER_GAME) problems.push(`A game needs ${QUESTIONS_PER_GAME} questions, and the file has ${questions.length}.`);
  if (problems.length > 0) stop(...problems, "Nothing was changed.");
}

const questions = readQuestions(files[0]);
check(questions);

console.log(`${questions.length} questions`);
for (const topic of TOPICS) {
  console.log(`  ${topic}: ${questions.filter((question) => question.topic === topic).length}`);
}

// MARK: Comparing and writing

const emulator = process.env.FIRESTORE_EMULATOR_HOST;
const root = `${emulator ? `http://${emulator}` : "https://firestore.googleapis.com"}/v1/`
  + `projects/${project}/databases/(default)/documents`;
const token = emulator ? "owner" : execFileSync("gcloud", ["auth", "print-access-token"], {encoding: "utf8"}).trim();

/** The document or list at `path`, or undefined when there is none. */
async function call(path, options = {}) {
  const response = await fetch(`${root}/${path}`, {
    ...options,
    headers: {
      "Authorization": `Bearer ${token}`,
      "Content-Type": "application/json",
      ...(emulator ? {} : {"x-goog-user-project": project}),
    },
  });
  // Only when reading. For a write it means there is no such database, so nothing was stored.
  if (response.status === 404 && !options.method) return undefined;
  if (!response.ok) {
    const {error} = await response.json().catch(() => ({}));
    // Not the server's message: it can quote what was sent.
    stop(`${options.method ?? "GET"} ${path.split("?")[0]} failed: ${response.status} ${error?.status ?? ""}`.trim());
  }
  return response.json();
}

const write = (path, fields) => call(path, {method: "PATCH", body: JSON.stringify({fields})});
const texts = (list) => ({arrayValue: {values: list.map((stringValue) => ({stringValue}))}});
const textsIn = (value) => (value?.arrayValue?.values ?? []).map((item) => item.stringValue);

const fieldsFor = ({text, choices, answer}) => ({
  text: {stringValue: text},
  choices: texts(choices),
  answer: {integerValue: String(answer)},
});

function isSame(fields, {text, choices, answer}) {
  return Object.keys(fields).length === 3 && fields.text?.stringValue === text
    && JSON.stringify(textsIn(fields.choices)) === JSON.stringify(choices)
    && fields.answer?.integerValue === String(answer);
}

const stored = new Map();
let pageToken = "";
do {
  const query = new URLSearchParams({pageSize: "300", ...(pageToken && {pageToken})});
  const page = await call(`triviaQuestions?${query}`);
  for (const doc of page?.documents ?? []) stored.set(doc.name.split("/").pop(), doc.fields ?? {});
  pageToken = page?.nextPageToken ?? "";
} while (pageToken);

const ids = questions.map((question) => question.id);
const added = questions.filter(({id}) => !stored.has(id));
const changed = questions.filter((question) => stored.has(question.id) && !isSame(stored.get(question.id), question));
const removed = [...stored.keys()].filter((id) => !ids.includes(id));
const listed = textsIn((await call("config/trivia"))?.fields?.questionIds);
const isListSame = JSON.stringify(listed) === JSON.stringify(ids);

for (const {id, topic} of added) console.log(`Add ${id} (${topic})`);
for (const {id, topic} of changed) console.log(`Change ${id} (${topic})`);
for (const id of removed) console.log(`Remove ${id}`);
console.log(`${added.length} to add, ${changed.length} to change, ${removed.length} to remove.`);

if (added.length + changed.length + removed.length === 0 && isListSame) {
  console.log("No changes.");
} else if (!apply) {
  console.log("Nothing was changed. Add --apply to publish.");
} else {
  // In this order a game that starts meanwhile never picks a question that isn't there.
  for (const question of [...added, ...changed]) await write(`triviaQuestions/${question.id}`, fieldsFor(question));
  if (!isListSame) await write("config/trivia", {questionIds: texts(ids)});
  for (const id of removed) await call(`triviaQuestions/${id}`, {method: "DELETE"});
  console.log("Done.");
}
