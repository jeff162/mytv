/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Whether the Flutter web build in clients/flutter/build/web is the code in this checkout, checked
// before a package carries it (scripts/pack.js). Packing copies the build as it is, and a stale one
// runs and looks fine, so the missing fix goes unnoticed until a phone is updated.
//
// - The build says where it came from: scripts/flutter-stamped.js writes the `git describe` stamp
//   into build.json beside it. The build is stale when a later commit, or an uncommitted edit made
//   after build.json was written, touched what goes into the web build (FLUTTER_WEB_SOURCES; Flutter
//   tests or the native projects do not count). The shared texts reach it as generated Dart in lib/.
// - A build from a commit outside this branch's history is stale too: it holds code HEAD does not.
// - A build whose origin cannot be told (no build.json, no git, a commit git does not know) is
//   treated as stale rather than current, or "cannot tell" becomes how a stale build gets through.
// - Stale stops the pack unless allowed, since packing an older build can be deliberate (a release
//   tarball on a machine that cannot build Flutter). A missing build always stops.

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

export const FLUTTER_WEB_SOURCES = [
  "clients/flutter/lib",
  "clients/flutter/web",
  "clients/flutter/assets",
  "clients/flutter/pubspec.yaml",
  "clients/flutter/pubspec.lock",
];

const WEB_DIR = path.join("clients", "flutter", "build", "web");

function git(repoRoot, args) {
  return execFileSync("git", args, {
    cwd: repoRoot,
    encoding: "utf8",
    stdio: ["ignore", "pipe", "ignore"],
  });
}

// The commit a `git describe --tags --always --dirty` stamp names: the hash after `-g` when it is
// past a tag, otherwise the tag itself or a bare hash.
export function stampRef(stamp) {
  const clean = stamp.replace(/-dirty$/, "");
  return /-g([0-9a-f]{7,40})$/.exec(clean)?.[1] ?? clean;
}

// Paths `git status` lists under the sources, each with whether it still exists. Porcelain v1 gives
// paths from the repository root; with -z a rename's entry is followed by its old path.
function uncommittedPaths(repoRoot) {
  const entries = git(repoRoot, [
    "status",
    "--porcelain=v1",
    "-z",
    "--untracked-files=all",
    "--",
    ...FLUTTER_WEB_SOURCES,
  ])
    .split("\0")
    .filter(Boolean);
  const paths = [];
  for (let i = 0; i < entries.length; i++) {
    const status = entries[i].slice(0, 2);
    paths.push(entries[i].slice(3));
    if (status[0] === "R" || status[0] === "C") i++;
  }
  return paths;
}

/**
 * The state of the Flutter web build:
 * - `{ state: "missing" }`
 * - `{ state: "current", stamp }`
 * - `{ state: "stale", stamp, reasons }`, each reason a line saying what is newer than the build
 */
export function flutterWebBuildState(repoRoot) {
  const webDir = path.join(repoRoot, WEB_DIR);
  if (!fs.existsSync(path.join(webDir, "index.html"))) return { state: "missing" };

  const buildJson = path.join(webDir, "build.json");
  let stamp = "";
  try {
    stamp = JSON.parse(fs.readFileSync(buildJson, "utf8")).build ?? "";
  } catch {
    // No build.json, or one that cannot be read: reported below as no stamp.
  }
  if (!stamp) {
    return {
      state: "stale",
      stamp: null,
      reasons: [
        "It does not say which commit it was built from (no build stamp in build.json), so it cannot be checked.",
      ],
    };
  }

  let commit;
  try {
    commit = git(repoRoot, [
      "rev-parse",
      "--verify",
      "--quiet",
      `${stampRef(stamp)}^{commit}`,
    ]).trim();
  } catch {
    return {
      state: "stale",
      stamp,
      reasons: [`Git cannot find the commit it was built from here, so it cannot be checked.`],
    };
  }

  try {
    git(repoRoot, ["merge-base", "--is-ancestor", commit, "HEAD"]);
  } catch {
    return {
      state: "stale",
      stamp,
      reasons: ["It was built from a commit that is not in this branch's history."],
    };
  }

  const reasons = [];
  const newer = git(repoRoot, [
    "log",
    "--format=%h %s",
    `${commit}..HEAD`,
    "--",
    ...FLUTTER_WEB_SOURCES,
  ])
    .split("\n")
    .filter(Boolean);
  if (newer.length > 0) {
    reasons.push(
      `${newer.length} later ${newer.length === 1 ? "commit changes" : "commits change"} it:`,
      ...newer.map((line) => `    ${line}`),
    );
  }

  // An uncommitted file counts only if it changed after the build, so building and then packing
  // work in progress goes through. A deleted file has no time to compare, so it counts.
  const builtAt = fs.statSync(buildJson).mtimeMs;
  const edited = uncommittedPaths(repoRoot).filter((file) => {
    try {
      return fs.statSync(path.join(repoRoot, file)).mtimeMs > builtAt;
    } catch {
      return true;
    }
  });
  if (edited.length > 0) {
    reasons.push(
      "Uncommitted changes made after it was built:",
      ...edited.map((file) => `    ${file}`),
    );
  }

  return reasons.length > 0 ? { state: "stale", stamp, reasons } : { state: "current", stamp };
}

/**
 * Throws, with what to do, when the build is missing, or stale and not allowed. `rebuild` is the
 * command that makes a current build and `packAnyway` the one that packs a stale build, both said in
 * the message.
 */
export function checkFlutterWebBuild(repoRoot, { allowStale, rebuild, packAnyway }) {
  const result = flutterWebBuildState(repoRoot);
  if (result.state === "missing") {
    throw new Error(
      `No Flutter web build in ${WEB_DIR}, so the package would have no phone app. ` +
        `Run ${rebuild}, or unpack a tarball made elsewhere with npm run pack:flutter-web into clients/flutter/build.`,
    );
  }
  if (result.state === "current") {
    console.log(`✓ The Flutter web build (${result.stamp}) is current.`);
    return;
  }
  const summary = [
    `The Flutter web build in ${WEB_DIR}${result.stamp ? ` (${result.stamp})` : ""} may be out of date.`,
    ...result.reasons.map((line) => (line.startsWith("    ") ? line : `  ${line}`)),
  ].join("\n");
  if (allowStale) {
    console.warn(`⚠️  ${summary}\nPacking it anyway (--allow-stale-flutter-web).`);
    return;
  }
  throw new Error(
    `${summary}\nRun ${rebuild} to rebuild it, or pack it as it is with:\n  ${packAnyway}`,
  );
}
