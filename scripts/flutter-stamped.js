/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Runs a flutter command in clients/flutter with the build stamp passed as
// --dart-define=MYTV_BUILD, for example:
//   npm run build:flutter -- linux --release
//
// The stamp goes in through --dart-define, not into the generated app_metadata.dart, because that
// file is committed: writing the commit into it would dirty the tree on every build, and the stamp
// would then always end in "-dirty".
//
// A web build also gets an id of its own (MYTV_WEB_BUILD_ID), written next to it in build.json, so
// the running app can tell when the server holds a different build and offer to reload. The stamp
// cannot serve: rebuilding uncommitted work gives the same "-dirty" stamp every time.

import { spawnSync } from "node:child_process";
import { copyFileSync, mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describeBuild } from "./build-stamp.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
const stamp = describeBuild();
if (stamp) args.push(`--dart-define=MYTV_BUILD=${stamp}`);
const isWebBuild = args[0] === "build" && args[1] === "web";
const webBuildId = new Date().toISOString();
if (isWebBuild) args.push(`--dart-define=MYTV_WEB_BUILD_ID=${webBuildId}`);

const flutterDir = path.join(repoRoot, "clients", "flutter");
const result = spawnSync("flutter", args, {
  cwd: flutterDir,
  stdio: "inherit",
  // flutter is a .bat on Windows, which spawn only finds through the shell.
  shell: process.platform === "win32",
});
if (result.status === 0 && isWebBuild) {
  writeFileSync(
    path.join(flutterDir, "build", "web", "build.json"),
    `${JSON.stringify({ id: webBuildId, build: stamp })}\n`,
  );
  // Temporary, to be removed in the week after 2026-12-05. Builds before the app carried its own
  // Roboto had Flutter's fallback copy at this path, and their Reload to update stops at any file
  // the server no longer has, so an install of one could not update. A copy at the old path lets
  // it reach a build that skips missing files. Remove once no installs of those builds remain.
  const webDir = path.join(flutterDir, "build", "web");
  const oldFallbackFont = path.join(webDir, "assets", "fonts", "fallback", "Roboto-Regular.ttf");
  mkdirSync(path.dirname(oldFallbackFont), { recursive: true });
  copyFileSync(
    path.join(webDir, "assets", "assets", "fonts", "Roboto-Regular.ttf"),
    oldFallbackFont,
  );
}
process.exit(result.status ?? 1);
