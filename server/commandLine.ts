/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Options on the server's entry point that print something and exit without
// starting a server (docs/backlog/server-packages.md → "Command-line tools").
//
// server.ts imports this module first, and module bodies run in import order,
// so an option is handled here before server/db.ts opens the database as it
// loads. Printing a config file must not create or migrate `mytv.db` in
// whatever folder the command was run from.

import dotenv from "dotenv";
import { buildCaddyfile, readHttpsSettings } from "./caddy";

if (process.argv.includes("--caddyfile")) {
  dotenv.config({ quiet: true });
  try {
    process.stdout.write(buildCaddyfile(readHttpsSettings()));
    process.exit(0);
  } catch (err) {
    console.error(`❌ ${(err as Error).message}`);
    process.exit(1);
  }
}
