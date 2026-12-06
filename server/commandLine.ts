/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Options on the server's entry point that print something and exit without
// starting a server (docs/architecture.md → "Local App Hosting"
// and "Headless Linux server packages").
//
// - Anything it does not know is refused with the usage, rather than ignored:
//   an ignored typo (`--systemd`) used to start a second server.
// - `--server` starts the server. A checkout's `node server.ts` starts it
//   with no option too, as `npm start` and PM2 do; the packages' `mytv`
//   command shows the usage instead, since it is what people type, and their
//   units pass `--server`.
// - Not in the desktop app, whose process carries Electron's own options.
//
// server.ts imports this module right after server/loadEnv.ts, and module
// bodies run in import order, so an option is handled here with `.env`
// loaded and before server/db.ts opens the database as it loads. Printing a
// config file must not create or migrate `mytv.db` in whatever folder the
// command was run from.

import os from "os";
import path from "path";

import { caddyAdminAddress } from "./bundledCaddy";
import { buildCaddyfile, readHttpsSettings } from "./caddy";
import { readRootCertificate } from "./caddyLink";
import { systemdUnitForThisProcess } from "./systemdUnit";

// As server/db.ts works it out, which this module runs before.
const dataDir = path.dirname(path.resolve(process.env.DB_NAME || "mytv.db"));

// For comparing with the fingerprint a device shows for the certificate it was given. Read from
// Caddy's admin interface rather than a browser, which would show whatever certificate reached it.
async function certificateFingerprint(): Promise<string> {
  const admin = caddyAdminAddress(dataDir);
  const certificate = await readRootCertificate(admin);
  if (!certificate) {
    const where = "socketPath" in admin ? admin.socketPath : admin.host;
    throw new Error(
      `Caddy's certificate authority could not be read from its admin interface (${where}). Caddy may not be running, or may not have issued a certificate yet.`,
    );
  }
  return [
    `Caddy's root certificate: ${certificate.name}`,
    `  SHA-256: ${certificate.sha256}`,
    `  SHA-1:   ${certificate.sha1}`,
    `  Expires: ${certificate.expires.toISOString().slice(0, 10)}`,
    "",
  ].join("\n");
}

const OPTIONS: Record<string, () => string | Promise<string>> = {
  "--caddyfile": () => buildCaddyfile(readHttpsSettings()),
  "--certificate-fingerprint": certificateFingerprint,
  "--systemd-unit": systemdUnitForThisProcess,
};

function usage(): string {
  const command = process.env.MYTV_COMMAND ? "mytv" : "node server.ts";
  return [
    `Usage: ${command} [--server | --caddyfile | --certificate-fingerprint | --systemd-unit | --help]`,
    "",
    "  --server                   start the server",
    "  --caddyfile                print the Caddyfile for a Caddy of your own",
    "  --certificate-fingerprint  print the fingerprint of Caddy's root certificate",
    "  --systemd-unit             print a systemd unit that starts the server at boot",
    "  --help                     show this",
    "",
    `Data folder: ${dataDir}`,
    "",
  ].join("\n");
}

if (!process.env.MYTV_ELECTRON_RUNTIME) {
  const known = new Set([...Object.keys(OPTIONS), "--server", "--help", "-h"]);
  const unknown = process.argv.slice(2).find((arg) => !known.has(arg));
  if (unknown) {
    console.error(`❌ Unknown option ${unknown}.\n`);
    process.stderr.write(usage());
    process.exit(2);
  }
  if (process.argv.includes("--help") || process.argv.includes("-h")) {
    process.stdout.write(usage());
    process.exit(0);
  }
}

const option = Object.keys(OPTIONS).find((name) => process.argv.includes(name));
if (option) {
  try {
    process.stdout.write(await OPTIONS[option]());
    process.exit(0);
  } catch (err) {
    console.error(`❌ ${(err as Error).message}`);
    process.exit(1);
  }
}

// The `.deb` runs the server as its `mytv` user, under systemd (MYTV_SERVICE_USER, which its `mytv`
// command sets). Started by hand as anyone else, it would leave files in the data folder that the
// service cannot open, or find the service already holding its ports. So only the print-and-exit
// options above work for other users, and starting the server is left to systemd.
const serviceUser = process.env.MYTV_SERVICE_USER;
if (serviceUser && os.userInfo().username !== serviceUser) {
  console.error(
    `❌ The MyTV server runs as the ${serviceUser} service. Start it with \`sudo systemctl start mytv\`, and read its log with \`journalctl -u mytv\`.`,
  );
  process.exit(1);
}
