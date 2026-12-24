/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// The MyTV shortcut in the Windows zip's folder, beside `mytv-bin` and `mytv-data`, so the program
// is easy to find without opening `mytv-bin`.
//
// - MyTV.exe cannot itself sit at the top of the folder: Electron loads its DLLs and resources from
//   the exe's own folder, so it stays in `mytv-bin` with them (scripts/pack.js).
// - The zip cannot carry the shortcut. A shortcut names its program by absolute path, and where the
//   zip is extracted is known only once it runs, so MyTV writes it at each start instead.
// - It is written whenever it is missing or names another program. After the folder is moved or
//   copied, the next start from `mytv-bin` points it at this copy; a user who deletes it gets it
//   back, which nobody is expected to mind.
// - Made on the user's machine, it carries no mark of a download, so Windows gives no security
//   prompt for it.
//
// Nothing here imports Electron; electron/main.ts passes in Electron's shortcut functions, so the
// rule is tested on its own (server/tests/portableShortcut.test.ts).

import path from "path";

/** The shortcut's name in the zip's folder. */
export const PORTABLE_SHORTCUT = "MyTV.lnk";
// The folder the Windows zip holds the program in (`PORTABLE_PROGRAM_FOLDER` in scripts/pack.js).
export const PORTABLE_PROGRAM_FOLDER = "mytv-bin";

export type ShortcutFiles = {
  exists(file: string): boolean;
  /** The program the shortcut runs, or null when it cannot be read. */
  read(file: string): string | null;
  /** Writes the shortcut to run `target`, replacing the file when `replace` is set. */
  write(file: string, target: string, replace: boolean): boolean;
};

export type ShortcutResult = "unchanged" | "written" | "failed";

/**
 * Writes the zip folder's shortcut when it is missing or names another program. Returns null when
 * this copy is not the zip's `mytv-bin\MyTV.exe` in `portableDir`, such as an installed app, a
 * MyTV.exe moved out of `mytv-bin`, or a packaged app started for a check with
 * PORTABLE_EXECUTABLE_DIR.
 */
export function repairPortableShortcut(
  execPath: string,
  portableDir: string | null,
  files: ShortcutFiles,
): { file: string; result: ShortcutResult } | null {
  if (!portableDir) return null;
  const programFolder = path.win32.dirname(execPath);
  if (!samePath(programFolder, path.win32.join(portableDir, PORTABLE_PROGRAM_FOLDER))) return null;

  const file = path.win32.join(portableDir, PORTABLE_SHORTCUT);
  const exists = files.exists(file);
  const target = exists ? files.read(file) : null;
  if (target !== null && samePath(target, execPath)) return { file, result: "unchanged" };
  return { file, result: files.write(file, execPath, exists) ? "written" : "failed" };
}

function samePath(a: string, b: string): boolean {
  return path.win32.normalize(a).toLowerCase() === path.win32.normalize(b).toLowerCase();
}
