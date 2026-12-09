// Keeps the owner's personal details (household names, email addresses,
// host names, home paths) out of tracked files. The pre-commit hook runs it
// on the staged files; run with no arguments, it checks every tracked file.
//
// - The term list is not in the repository, because a committed list would
//   itself publish everything it protects. It lives in notes/ (gitignored),
//   so on any other clone, and in CI, the check does nothing.
// - The list is kept by hand rather than read from a database: the only
//   production database holds test data, so a list built from it would
//   match nothing and pass while checking for the wrong names.
// - The number of terms loaded is printed on every run, so a check that
//   looked for nothing is visible rather than a clean pass, and an empty
//   list fails.
// - The owner's name is meant to appear in the authorship and copyright
//   lines. notes/personal-data-allow.txt lists those exact phrases, which
//   are removed from a line before it is checked, so the name anywhere
//   else is still caught.

import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const TERMS_FILE = "notes/personal-data-terms.txt";
const ALLOW_FILE = "notes/personal-data-allow.txt";

// One entry per line; blank lines and lines starting with # are skipped.
// Returns null when the file does not exist.
function readList(file) {
  let text;
  try {
    text = readFileSync(path.join(ROOT, file), "utf8");
  } catch {
    return null;
  }
  return text
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith("#"));
}

// Case-insensitive, and bounded only where the term's own edge is a word
// character: "Pat" must not match "path", but a term ending in punctuation,
// such as a path, has no word edge to assert.
function toPattern(term) {
  const escaped = term.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const left = /^\w/.test(term) ? "\\b" : "";
  const right = /\w$/.test(term) ? "\\b" : "";
  return new RegExp(`${left}${escaped}${right}`, "i");
}

const terms = readList(TERMS_FILE);
if (terms === null) {
  console.log(`Personal-data check: no ${TERMS_FILE}, skipped.`);
  process.exit(0);
}
if (terms.length === 0) {
  console.error(
    `Personal-data check: ${TERMS_FILE} is empty, so nothing was checked. ` +
      "Add terms, or delete the file to skip the check.",
  );
  process.exit(1);
}

const allowed = readList(ALLOW_FILE) ?? [];
const patterns = terms.map((term) => ({ term, re: toPattern(term) }));

// Only tracked content can leak, so the full sweep lists git's files rather
// than the directory, which also keeps the gitignored lists out of it.
const named = process.argv.slice(2);
const files = named.length
  ? named
  : execFileSync("git", ["ls-files"], { cwd: ROOT, encoding: "utf8" }).split("\n").filter(Boolean);

console.log(`Personal-data check: ${terms.length} terms, ${files.length} files.`);

let found = 0;
for (const file of files) {
  let bytes;
  try {
    bytes = readFileSync(path.resolve(ROOT, file));
  } catch {
    continue;
  }
  // Git's own test for binary, a NUL in the first 8 KB: a short term can turn
  // up by chance in compressed bytes such as an image's pixels.
  if (bytes.subarray(0, 8000).includes(0)) continue;
  bytes
    .toString("utf8")
    .split(/\r?\n/)
    .forEach((line, index) => {
      let checked = line;
      for (const phrase of allowed) checked = checked.split(phrase).join("");
      for (const { term, re } of patterns) {
        if (!re.test(checked)) continue;
        console.error(`${file}:${index + 1}: "${term}"`);
        console.error(`    ${line.trim().slice(0, 160)}`);
        found++;
      }
    });
}

if (found > 0) {
  console.error(
    `Personal-data check: ${found} found. Replace them with made-up values ` +
      `(docs/agent-profile.md), or add an authorship phrase to ${ALLOW_FILE}.`,
  );
  process.exit(1);
}
