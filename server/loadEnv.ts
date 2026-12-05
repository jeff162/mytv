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

import dotenv from "dotenv";

dotenv.config({ path: process.env.MYTV_ENV_FILE || ".env" });
