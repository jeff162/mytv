/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Loads `.env` into process.env. server.ts imports this module before any
// other, because module bodies run in import order and several server
// modules read settings as they load (DB_NAME in server/db.ts, CACHE_DIR in
// server/imageCache.ts, GEMINI_API_KEY in server/ai.ts). Called from the
// body of server.ts instead, it ran after those imports, so a value set only
// in `.env` was ignored. Values already in the environment win, as the
// Electron main process relies on: it loads its own `.env` files and sets
// DB_NAME and CACHE_DIR before importing the server.
//
// MYTV_ENV_FILE names the file instead of `.env` in the working directory.
// The headless Linux packages' `mytv` command sets it, because their settings
// are not in the folder the server runs from (docs/architecture.md
// → "Headless Linux server packages").
//
// - It says which file it read, by its full path, or that there is none
//   there. dotenv's own line names the file relative to the working
//   directory, which the `mytv` command sets to the data folder, so a `.env`
//   that was never read looked like the one being used.
// - On stderr, so `--caddyfile > Caddyfile` writes only the Caddyfile.
// - Not in the desktop app, whose main process loads its `.env` files itself
//   and logs each one before loading the server.

import dotenv from "dotenv";
import path from "path";

if (!process.env.MYTV_ELECTRON_RUNTIME) {
  const file = path.resolve(process.env.MYTV_ENV_FILE || ".env");
  const result = dotenv.config({ path: file, quiet: true });
  const code = (result.error as NodeJS.ErrnoException | undefined)?.code;
  if (!result.error) {
    console.error(`Settings: read ${Object.keys(result.parsed ?? {}).length} from ${file}`);
  } else if (code === "ENOENT") {
    console.error(`Settings: no file at ${file}, so the defaults are used`);
  } else {
    // dotenv's message repeats the path; for the common case, a settings file only root can read
    // (the .deb's), the plain reason is enough.
    const reason = code === "EACCES" ? "permission denied" : result.error.message;
    console.error(`Settings: could not read ${file} (${reason}), so the defaults are used`);
  }
}
