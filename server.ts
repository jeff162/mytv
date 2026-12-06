/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */
// --- Core System Model ---
// One household server: a local SQLite database (`mytv.db`) holding every
// profile under the single `local` account. There is no login; clients pick
// a profile and send its id in the `x-profile-id` header (see
// `server/auth.ts`). The trust boundary is the household network.
//
// The server also announces itself on the local network using mDNS (e.g.,
// `mytv.local`) so that users can reach the UI from TVs or phones without
// knowing the specific IP address.
//
// This file is the entry point only. It settles which process owns the
// installation, then loads the server (`server/main.ts`), whose module-level
// setup (database, image cache, AI client) happens at import time in
// `server/db.ts`, `server/imageCache.ts`, `server/ai.ts`. Per-route logic
// lives under `server/routes/` (one Express.Router per resource) with shared
// business logic in `server/services/`.

// These two first, in this order: `.env` is loaded before any module reads
// a setting, and a print-and-exit option runs before anything opens the
// database.
// In this order, before anything else: `.env` is loaded before any module
// reads a setting, and a print-and-exit option runs before anything opens the
// database.
import "./server/loadEnv";
import "./server/commandLine";

import { DEFAULT_PORT } from "./server/caddy";
import {
  claimInstance,
  conflictMessage,
  databaseClaim,
  mdnsClaim,
  portClaim,
} from "./shared/instanceLock";

// Owning the installation comes before touching any of it: its database, its
// mDNS name, its port and its Caddy, which shares its data folder. A second
// start by mistake once overwrote the running server's pidfile, and would have
// stopped its Caddy as one left over from a crash. The locks are the same ones
// the desktop app takes, so neither can start on what the other is using. The
// desktop app takes them itself, before it loads this file.
if (!process.env.MYTV_ELECTRON_RUNTIME) {
  const ownership = await claimInstance([
    databaseClaim(process.env.DB_NAME || "mytv.db"),
    portClaim(Number(process.env.PORT) || DEFAULT_PORT),
    mdnsClaim(process.env.MDNS_NAME || "mytv"),
  ]);
  if (!ownership.owned) {
    console.error(`❌ ${conflictMessage(ownership)} This one does not start.`);
    process.exit(1);
  }
}

await import("./server/main");
