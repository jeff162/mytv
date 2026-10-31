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

import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { describeBuild } from './build-stamp.js';

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const stamp = describeBuild();
if (stamp) args.push(`--dart-define=MYTV_BUILD=${stamp}`);

const result = spawnSync('flutter', args, {
  cwd: path.join(repoRoot, 'clients', 'flutter'),
  stdio: 'inherit',
  // flutter is a .bat on Windows, which spawn only finds through the shell.
  shell: process.platform === 'win32',
});
process.exit(result.status ?? 1);
