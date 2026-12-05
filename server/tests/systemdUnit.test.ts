/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";

import { buildSystemdUnit } from "../systemdUnit";

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), "mytv-systemd-unit-"));
after(() => fs.rmSync(tempDir, { recursive: true, force: true }));

function setting(unit: string, name: string): string | undefined {
  return unit.match(new RegExp(`^${name}=(.*)$`, "m"))?.[1];
}

test("paths with spaces, quotes and systemd's specifier and variable characters reach the command intact", () => {
  const unit = buildSystemdUnit({
    command: ["/opt/My TV/node", "--title=100%", '/home/a$b/it\'s "here"\\server.js'],
    workingDirectory: "/srv/My TV/100%",
    user: "mytv",
  });
  assert.equal(
    setting(unit, "ExecStart"),
    String.raw`"/opt/My TV/node" --title=100%% "/home/a$$b/it's \"here\"\\server.js"`,
  );
  assert.equal(setting(unit, "WorkingDirectory"), "/srv/My TV/100%%");
});

// Printed from a folder with no database, as the user running it, the unit runs the same Node,
// options and entry point from that folder; and printing it must not create a database there.
test("--systemd-unit prints the unit for the installation it runs from without opening the database", () => {
  const tsx = import.meta.resolve("tsx");
  const entry = path.join(repoRoot, "server.ts");
  const env = { ...process.env };
  delete env.DB_NAME;
  const unit = execFileSync(process.execPath, ["--import", tsx, entry, "--systemd-unit"], {
    cwd: tempDir,
    env,
    encoding: "utf8",
    timeout: 60_000,
  });
  assert.equal(setting(unit, "ExecStart"), `${process.execPath} --import ${tsx} ${entry}`);
  assert.equal(setting(unit, "WorkingDirectory"), fs.realpathSync(tempDir));
  assert.equal(setting(unit, "User"), os.userInfo().username);
  assert.deepEqual(fs.readdirSync(tempDir), []);
});
