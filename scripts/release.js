/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// `npm run release -- <version>` starts a release (docs/RELEASE.md): it commits the version and its
// changelog section, tags the commit v<version> and pushes both. The tag starts the release
// workflow, which builds every package and leaves them on a draft GitHub release to try before
// publishing.
//
// - It starts only from a clean main that matches origin, so the tag lands on a commit CI has
//   tested and nothing uncommitted rides along into the release commit.
// - It asks before writing anything, after saying what it will do. --yes skips the question.
// - The same version as package.json is allowed, for tagging a version already set by hand; the
//   version, Flutter metadata and changelog are then only committed if they changed.
// - The push is atomic, so main and the tag reach GitHub together or not at all.

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import readline from "node:readline/promises";
import { fileURLToPath } from "node:url";
import { changelogPath, prepareChangelog } from "./changelog.js";
import { generateFlutterMetadata } from "./generate-flutter-metadata.js";
import { spawnTool } from "./spawnTool.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const BRANCH = "main";

function git(...args) {
  return execFileSync("git", args, { cwd: repoRoot, encoding: "utf8" }).trim();
}

function gitSucceeds(...args) {
  try {
    execFileSync("git", args, { cwd: repoRoot, stdio: "ignore" });
    return true;
  } catch {
    return false;
  }
}

function checkRepository(tag) {
  const branch = git("branch", "--show-current");
  if (branch !== BRANCH)
    throw new Error(`Release from ${BRANCH}, not ${branch || "a detached HEAD"}.`);
  if (git("status", "--porcelain")) throw new Error("Commit or stash your changes first.");
  git("fetch", "--quiet", "origin", BRANCH);
  if (git("rev-parse", "HEAD") !== git("rev-parse", `origin/${BRANCH}`)) {
    throw new Error(`${BRANCH} differs from origin/${BRANCH}: push or pull first.`);
  }
  if (gitSucceeds("rev-parse", "--quiet", "--verify", `refs/tags/${tag}`)) {
    throw new Error(`Tag ${tag} already exists here.`);
  }
  if (git("ls-remote", "--tags", "origin", `refs/tags/${tag}`)) {
    throw new Error(`Tag ${tag} already exists on origin.`);
  }
}

async function confirm(question) {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  try {
    return /^y(es)?$/i.test((await rl.question(`${question} [y/N] `)).trim());
  } finally {
    rl.close();
  }
}

async function main() {
  const args = process.argv.slice(2);
  const yes = args.includes("--yes");
  const versions = args.filter((arg) => arg !== "--yes");
  const version = versions[0]?.replace(/^v/, "");
  if (versions.length !== 1 || !/^\d+\.\d+\.\d+$/.test(version)) {
    throw new Error("Usage: npm run release -- <major.minor.patch> [--yes]");
  }
  const tag = `v${version}`;
  checkRepository(tag);

  const current = JSON.parse(fs.readFileSync(path.join(repoRoot, "package.json"), "utf8")).version;
  // The local date: toISOString's is UTC, which is already tomorrow on an evening in the Americas.
  const now = new Date();
  const date = [now.getFullYear(), now.getMonth() + 1, now.getDate()]
    .map((part) => String(part).padStart(2, "0"))
    .join("-");
  const changelog = prepareChangelog(fs.readFileSync(changelogPath, "utf8"), version, date);

  console.log(`Release ${tag} from ${git("log", "-1", "--format=%h %s")}:`);
  console.log(
    current === version
      ? `  - package.json is already ${version}`
      : `  - set the version from ${current} to ${version}, with the Flutter metadata`,
  );
  console.log(`  - date the changelog's ${version} section ${date}`);
  console.log(`  - commit, tag ${tag}, and push ${BRANCH} and the tag to origin`);
  if (!yes && !(await confirm("Go ahead?"))) {
    console.log("Nothing changed.");
    return;
  }

  fs.writeFileSync(changelogPath, changelog);
  if (current !== version) {
    const result = spawnTool("npm", ["version", version, "--no-git-tag-version"], {
      cwd: repoRoot,
      stdio: "inherit",
    });
    if (result.status !== 0) throw new Error("npm version failed.");
  }
  generateFlutterMetadata();

  git("add", "--all");
  if (git("status", "--porcelain")) git("commit", "--quiet", "--message", `Release ${tag}`);
  git("tag", "--annotate", tag, "--message", `MyTV ${version}`);
  const push = ["push", "--atomic", "origin", BRANCH, `refs/tags/${tag}`];
  try {
    execFileSync("git", push, { cwd: repoRoot, stdio: "inherit" });
  } catch {
    throw new Error(
      `The push failed. The commit and tag are made here; retry with git ${push.join(" ")}`,
    );
  }
  console.log(
    `✓ Pushed ${tag}. The release workflow builds it into a draft release; publish that once ` +
      "the packages have been tried (docs/RELEASE.md).",
  );
}

main().catch((err) => {
  console.error(`❌ ${err.message}`);
  process.exit(1);
});
