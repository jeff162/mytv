/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Runs the cross-client sync test (clients/flutter/cross_client/): the real
// server API on a throwaway database, and Flutter's real sync code against
// it, so a change in what one side sends that the other does not read fails
// here rather than on a device. Arguments go on to `flutter test`, for
// example:
//   npm run test:cross-client -- --name "Flutter to web"
//
// - The API is the one the server ships (server/api.ts), started in this
//   process; Flutter runs as a child, so this process stays free to answer
//   it.
// - Nothing from the environment that would reach outside: `.env` is not
//   read, and no TMDB key is set, so no route calls TMDB.
// - The database is removed on exit, whether the test passed or not.
// - A failed run says whether the system clock stepped back during it, as it
//   does repeatedly under WSL (clockSteps.ts). If it did not, the failure is
//   a real one. If it did, run the test again; when the same test fails that
//   way a second time, stop it depending on the clock, for example by
//   passing the edit's time in, so the clock is ruled out from then on.

import fs from "node:fs";
import type { AddressInfo } from "node:net";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import express from "express";

import { clockStepMessage, watchClock } from "./clockSteps";
import { spawnToolAsync } from "./spawnTool.js";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-cross-client-"));

// Read as their modules load, so set before the API is imported.
process.env.DB_NAME = path.join(tempDir, "mytv.db");
process.env.CACHE_DIR = path.join(tempDir, "cache");
delete process.env.TMDB_API_KEY;
delete process.env.PROVIDE_TMDB_KEY_TO_CLIENTS;

const { db } = await import("../server/db");
const { buildApi } = await import("../server/api");

const app = express();
app.use(buildApi());
const server = await new Promise<import("node:http").Server>((resolve) => {
  const listener = app.listen(0, "127.0.0.1", () => resolve(listener));
});
const baseUrl = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
console.log(`Cross-client test server: ${baseUrl}`);

function cleanUp() {
  server.close();
  db.close();
  fs.rmSync(tempDir, { recursive: true, force: true });
}

const stopWatchingClock = watchClock();
const flutter = spawnToolAsync(
  "flutter",
  [
    "test",
    "cross_client",
    // One file at a time: the household sources setting is the server's,
    // and a test changes it.
    "--concurrency=1",
    `--dart-define=MYTV_CROSS_CLIENT_URL=${baseUrl}`,
    ...process.argv.slice(2),
  ],
  { cwd: path.join(repoRoot, "clients", "flutter"), stdio: "inherit" },
);
// Ctrl+C reaches flutter too, as the same process group; this only waits
// for it to stop, so the cleanup below still runs.
process.on("SIGINT", () => {});
const status = await new Promise<number>((resolve) => {
  flutter.on("error", (error) => {
    console.error(`Could not start flutter: ${error.message}`);
    resolve(1);
  });
  flutter.on("close", (code) => resolve(code ?? 1));
});
const clockSteps = stopWatchingClock();
if (status !== 0) console.error(`\n${clockStepMessage(clockSteps)}`);
cleanUp();
process.exit(status);
