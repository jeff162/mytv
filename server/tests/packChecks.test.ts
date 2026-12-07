import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";

import { flutterWebBuildState, stampRef } from "../../scripts/flutterWebBuildCheck.js";
import { parseOptions } from "../../scripts/pack.js";

const tempDirs: string[] = [];

test.after(() => {
  for (const dir of tempDirs) fs.rmSync(dir, { recursive: true, force: true });
});

function git(repo: string, ...args: string[]) {
  return execFileSync("git", args, {
    cwd: repo,
    encoding: "utf8",
    env: {
      ...process.env,
      GIT_AUTHOR_NAME: "Test",
      GIT_AUTHOR_EMAIL: "test@example.com",
      GIT_COMMITTER_NAME: "Test",
      GIT_COMMITTER_EMAIL: "test@example.com",
    },
  }).trim();
}

function write(repo: string, file: string, text: string) {
  fs.mkdirSync(path.dirname(path.join(repo, file)), { recursive: true });
  fs.writeFileSync(path.join(repo, file), text);
}

function commit(repo: string, file: string, text: string, message: string) {
  write(repo, file, text);
  git(repo, "add", "--all");
  git(repo, "commit", "--quiet", "--message", message);
}

// A repository with one commit of Flutter source and a web build made from it, written a second in
// the past so that a file edited afterwards is newer than the build.
function repoWithBuild(stamp: (head: string) => string = (head) => `v0.1.0-1-g${head}`) {
  const repo = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-packcheck-"));
  tempDirs.push(repo);
  git(repo, "init", "--quiet");
  write(repo, ".gitignore", "clients/flutter/build/\n");
  commit(repo, "clients/flutter/lib/main.dart", "void main() {}\n", "Start");
  const head = git(repo, "rev-parse", "--short=7", "HEAD");
  write(repo, "clients/flutter/build/web/index.html", "<html></html>\n");
  const buildJson = path.join(repo, "clients/flutter/build/web/build.json");
  fs.writeFileSync(buildJson, JSON.stringify({ id: "x", build: stamp(head) }));
  const past = new Date(Date.now() - 1000);
  fs.utimesSync(buildJson, past, past);
  return repo;
}

test("the commit is read from each form of build stamp", () => {
  assert.equal(stampRef("v0.6.0-219-gb4b3131-dirty"), "b4b3131");
  assert.equal(stampRef("v0.6.0-219-gb4b3131"), "b4b3131");
  assert.equal(stampRef("v0.6.0"), "v0.6.0");
  assert.equal(stampRef("b4b3131-dirty"), "b4b3131");
});

test("no build is missing", () => {
  const repo = repoWithBuild();
  fs.rmSync(path.join(repo, "clients/flutter/build"), { recursive: true });
  assert.deepEqual(flutterWebBuildState(repo), { state: "missing" });
});

test("a build from HEAD is current, and so is one from a tag or a bare hash", () => {
  assert.equal(flutterWebBuildState(repoWithBuild()).state, "current");
  const tagged = repoWithBuild(() => "v0.1.0");
  git(tagged, "tag", "v0.1.0");
  assert.equal(flutterWebBuildState(tagged).state, "current");
  assert.equal(flutterWebBuildState(repoWithBuild((head) => head)).state, "current");
});

test("a later commit to the Flutter app's sources makes the build stale and is named", () => {
  const repo = repoWithBuild();
  commit(repo, "clients/flutter/lib/main.dart", "void main() { run(); }\n", "Change the app");
  const result = flutterWebBuildState(repo);
  assert.equal(result.state, "stale");
  assert.match(
    (result.reasons ?? []).join("\n"),
    /1 later commit changes it:\n {4}\w+ Change the app/,
  );
});

test("a later commit elsewhere, Flutter tests included, leaves the build current", () => {
  const repo = repoWithBuild();
  commit(repo, "server/index.ts", "export {};\n", "Server change");
  commit(repo, "clients/flutter/test/main_test.dart", "void main() {}\n", "Test change");
  assert.equal(flutterWebBuildState(repo).state, "current");
});

test("an uncommitted edit counts only when made after the build", () => {
  const before = repoWithBuild();
  const file = path.join(before, "clients/flutter/lib/main.dart");
  fs.writeFileSync(file, "void main() { wip(); }\n");
  const earlier = new Date(Date.now() - 5000);
  fs.utimesSync(file, earlier, earlier);
  assert.equal(flutterWebBuildState(before).state, "current");

  const after = repoWithBuild();
  write(after, "clients/flutter/lib/new_page.dart", "class NewPage {}\n");
  const result = flutterWebBuildState(after);
  assert.equal(result.state, "stale");
  assert.match((result.reasons ?? []).join("\n"), /clients\/flutter\/lib\/new_page\.dart/);
});

test("a deleted source file makes the build stale, since when it went cannot be told", () => {
  const repo = repoWithBuild();
  fs.rmSync(path.join(repo, "clients/flutter/lib/main.dart"));
  assert.equal(flutterWebBuildState(repo).state, "stale");
});

test("a build whose origin cannot be told is stale, not current", () => {
  const unstamped = repoWithBuild(() => "");
  assert.equal(flutterWebBuildState(unstamped).state, "stale");
  const unknown = repoWithBuild(() => "v9.9.9-1-gdeadbee");
  assert.equal(flutterWebBuildState(unknown).state, "stale");
});

test("a build from a commit outside this branch's history is stale", () => {
  const repo = repoWithBuild();
  const main = git(repo, "rev-parse", "--abbrev-ref", "HEAD");
  git(repo, "checkout", "--quiet", "-b", "other");
  commit(repo, "clients/flutter/lib/main.dart", "void main() { other(); }\n", "Other branch");
  const other = git(repo, "rev-parse", "--short=7", "HEAD");
  git(repo, "checkout", "--quiet", main);
  fs.writeFileSync(
    path.join(repo, "clients/flutter/build/web/build.json"),
    JSON.stringify({ build: `v0.1.0-2-g${other}` }),
  );
  const result = flutterWebBuildState(repo);
  assert.equal(result.state, "stale");
  assert.match((result.reasons ?? []).join("\n"), /not in this branch's history/);
});

test("pack options: every target takes the shared ones, and only pack:server takes --arch", () => {
  assert.deepEqual(parseOptions("win", ["--allow-stale-flutter-web", "--skip-build"]), {
    "allow-stale-flutter-web": true,
    "skip-build": true,
  });
  assert.deepEqual(parseOptions("server", ["--arch", "arm64"]), { arch: "arm64" });
  assert.throws(() => parseOptions("win", ["--arch", "arm64"]), /pack:win does not take --arch/);
  assert.throws(() => parseOptions("server", ["--arch"]), /--arch needs a value/);
  assert.throws(() => parseOptions("mac", ["--allow-stale"]), /takes:\n {2}--skip-build/);
});
