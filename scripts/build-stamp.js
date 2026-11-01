/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The commit a build came from, shown as "Build" in both clients' About screens.
//
// - The package.json version is bumped by hand at release time, so every build between two releases
//   reports the same version. This answers "which build is this?" when the version can't.
// - `git describe` rather than a bare hash, because it reads without a lookup:
//   `v0.6.0-14-ga1b2c3d-dirty` is 14 commits past the v0.6.0 tag, at commit a1b2c3d, with
//   uncommitted changes. With no reachable tag (or a shallow CI clone without tags) `--always`
//   falls back to the bare hash, which is why the Electron workflow checks out full history.
// - Empty when git can't answer (no git, or a source archive), since refusing to build over an
//   About line would be the wrong trade. The web About screen hides the line then; Flutter's shows
//   "Build: unstamped (dev)", because a direct `flutter run` is a common way to get no stamp there.
// - Kept separate from the version rather than suffixed onto it, so anything that reads or
//   compares the version (electron-builder, pubspec) never has to parse past a build id.

import { execFileSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

/** @returns {string} */
export function describeBuild() {
  try {
    return execFileSync('git', ['describe', '--tags', '--always', '--dirty'], {
      cwd: repoRoot,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'ignore'],
    }).trim();
  } catch {
    return '';
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  console.log(describeBuild() || '(no build stamp: git could not describe this tree)');
}
