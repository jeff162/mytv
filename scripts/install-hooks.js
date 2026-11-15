// Points git at the repository's hooks (.githooks: pre-commit and pre-push)
// by setting core.hooksPath. Run by npm's `prepare` on every install, so it
// must never fail the install or surprise whoever runs it:
// - Outside a git checkout (a tarball, CI) there is nothing to do.
// - A core.hooksPath set to something else is someone's own setup, and is
//   left alone with a note.
// - Hooks already in .git/hooks would stop running once core.hooksPath is
//   set, so then nothing changes and the note says how to switch.

import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import path from "node:path";

const HOOKS_PATH = ".githooks";
const HOOKS = ["pre-commit", "pre-push"];

function git(...args) {
  return execFileSync("git", args, {
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  }).trim();
}

function install() {
  if (process.env.CI) return;
  let gitDir;
  try {
    gitDir = git("rev-parse", "--git-dir");
  } catch {
    return;
  }
  let current = "";
  try {
    current = git("config", "--get", "core.hooksPath");
  } catch {
    // Unset.
  }
  if (current === HOOKS_PATH) return;
  const manual = `git config core.hooksPath ${HOOKS_PATH}`;
  if (current) {
    console.log(`Git hooks: core.hooksPath is ${current}, left alone. To use MyTV's: ${manual}`);
    return;
  }
  const existing = HOOKS.filter((hook) => existsSync(path.join(gitDir, "hooks", hook)));
  if (existing.length > 0) {
    console.log(
      `Git hooks: .git/hooks has ${existing.join(" and ")}, which MyTV's would replace, so ` +
        `nothing changed. To use MyTV's: ${manual}`,
    );
    return;
  }
  git("config", "core.hooksPath", HOOKS_PATH);
  console.log(`Git hooks: using ${HOOKS_PATH} (pre-commit and pre-push).`);
}

try {
  install();
} catch (error) {
  console.log(`Git hooks: not installed (${error.message}).`);
}
