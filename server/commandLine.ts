/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Options on the server's entry point that print something and exit without
// starting a server (docs/backlog/server-packages.md → "Command-line tools").
//
// server.ts imports this module right after server/loadEnv.ts, and module
// bodies run in import order, so an option is handled here with `.env`
// loaded and before server/db.ts opens the database as it loads. Printing a
// config file must not create or migrate `mytv.db` in whatever folder the
// command was run from.

import { buildCaddyfile, readHttpsSettings } from "./caddy";
import { systemdUnitForThisProcess } from "./systemdUnit";

const OPTIONS: Record<string, () => string> = {
  "--caddyfile": () => buildCaddyfile(readHttpsSettings()),
  "--systemd-unit": systemdUnitForThisProcess,
};

const option = Object.keys(OPTIONS).find((name) => process.argv.includes(name));
if (option) {
  try {
    process.stdout.write(OPTIONS[option]());
    process.exit(0);
  } catch (err) {
    console.error(`❌ ${(err as Error).message}`);
    process.exit(1);
  }
}
