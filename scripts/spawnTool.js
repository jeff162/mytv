/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Runs a tool such as npm or flutter that is a .cmd/.bat file on Windows. Node starts those only
// through the shell, and an args array passed with shell: true is joined without quoting (Node warns,
// DEP0190), so on Windows the command line is built here with each argument quoted. Elsewhere the args
// go straight to the program with no shell. A real executable such as tar needs plain spawnSync.

import { spawn, spawnSync } from "node:child_process";

export function spawnTool(command, args, options = {}) {
  if (process.platform !== "win32") return spawnSync(command, args, options);
  const line = [command, ...args].map(quoteForCmd).join(" ");
  return spawnSync(line, { ...options, shell: true });
}

// The same, without blocking: for a caller that has to keep answering requests meanwhile, such as a
// server the tool talks to.
export function spawnToolAsync(command, args, options = {}) {
  if (process.platform !== "win32") return spawn(command, args, options);
  const line = [command, ...args].map(quoteForCmd).join(" ");
  return spawn(line, { ...options, shell: true });
}

function quoteForCmd(arg) {
  if (/^[\w.:=/\\@+,-]+$/.test(arg)) return arg;
  // cmd.exe has no safe way to escape these inside quotes; no caller passes them.
  if (/["%]/.test(arg)) throw new Error(`Cannot pass ${arg} through cmd.exe safely.`);
  return `"${arg}"`;
}
