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
import readline from "readline/promises";

import { qrCodeForTerminal } from "../shared/qrCode";
import { caddyLink } from "./bundledCaddy";
import { buildCaddyfile, readHttpsSettings } from "./caddy";
import {
  fingerprintMatches,
  flutterWebUrl,
  readRootCertificate,
  type RootCertificate,
} from "./caddyLink";
import { systemdUnitForThisProcess } from "./systemdUnit";

// As server/db.ts works it out, which this module runs before.
const dataDir = path.dirname(path.resolve(process.env.DB_NAME || "mytv.db"));

// Read from Caddy rather than a browser, which would show whatever certificate reached it.
async function caddyRootCertificate(): Promise<RootCertificate> {
  const link = caddyLink(dataDir);
  const certificate = await readRootCertificate(link);
  if (!certificate) {
    const where =
      "storageDir" in link
        ? `its data folder, ${link.storageDir}`
        : `its admin interface, ${"socketPath" in link.admin ? link.admin.socketPath : link.admin.host}`;
    throw new Error(
      `Caddy's certificate authority could not be read from ${where}. Caddy may not be running, or may not have issued a certificate yet.`,
    );
  }
  return certificate;
}

// For comparing with the fingerprint a device shows for the certificate it was given.
async function certificateFingerprint(): Promise<string> {
  const certificate = await caddyRootCertificate();
  return [
    `Caddy's root certificate: ${certificate.name}`,
    `  SHA-256: ${certificate.sha256}`,
    `  SHA-1:   ${certificate.sha1}`,
    `  Expires: ${certificate.expires.toISOString().slice(0, 10)}`,
    "",
  ].join("\n");
}

// Whether the fingerprint copied off a device (from the certificate's details there, which no page
// can alter) is Caddy's root certificate's. The one check a device cannot do for itself: a page
// served over the connection in question could announce a match whatever it was given, so the
// apps have no box for this (docs/backlog/https-setup.md → "Installing the certificate").
//
// The fingerprint is everything after the option, so a pasted one with spaces works unquoted, and
// it is asked for when there is none.
async function checkCertificate(): Promise<string> {
  const after = process.argv.slice(process.argv.indexOf(CHECK_CERTIFICATE) + 1).join(" ");
  const given = after.trim() || (await askForFingerprint());
  const certificate = await caddyRootCertificate();
  const matches = fingerprintMatches(given, certificate);
  if (matches === null) {
    throw new Error("That is not a whole SHA-256 or SHA-1 fingerprint.");
  }
  if (!matches) {
    throw new Error(
      `It does not match Caddy's root certificate (${certificate.name}), so it is not this server's certificate.`,
    );
  }
  return `✅ Matches Caddy's root certificate (${certificate.name}).\n`;
}

async function askForFingerprint(): Promise<string> {
  const prompt = readline.createInterface({ input: process.stdin, output: process.stderr });
  try {
    return await prompt.question("Fingerprint copied from the device: ");
  } finally {
    prompt.close();
  }
}

// The code a phone scans to open the Flutter build, the same address `GET /api/https` gives, for a
// server with no screen or browser nearby.
async function qrCode(): Promise<string> {
  const address = await flutterWebUrl(caddyLink(dataDir), readHttpsSettings());
  if (!address) {
    throw new Error(
      "Caddy is not serving the phone app over HTTPS, so there is no address to give phones. `--caddyfile` prints the sites it needs.",
    );
  }
  return `${qrCodeForTerminal(address)}\n${address}\n`;
}

const CHECK_CERTIFICATE = "--check-certificate";

const OPTIONS: Record<string, () => string | Promise<string>> = {
  "--caddyfile": () => buildCaddyfile(readHttpsSettings()),
  "--certificate-fingerprint": certificateFingerprint,
  [CHECK_CERTIFICATE]: checkCertificate,
  "--qr-code": qrCode,
  "--systemd-unit": systemdUnitForThisProcess,
};

function usage(): string {
  const command = process.env.MYTV_COMMAND ? "mytv" : "node server.ts";
  return [
    `Usage: ${command} [--server | --caddyfile | --certificate-fingerprint | --check-certificate [fingerprint] | --qr-code | --systemd-unit | --help]`,
    "",
    "  --server                   start the server",
    "  --caddyfile                print the Caddyfile for a Caddy of your own",
    "  --certificate-fingerprint  print the fingerprint of Caddy's root certificate",
    "  --check-certificate        say whether a fingerprint copied from a device is that",
    "                             certificate's (asked for when not given)",
    "  --qr-code                  print the code a phone scans to open the phone app",
    "  --systemd-unit             print a systemd unit that starts the server at boot",
    "  --help                     show this",
    "",
    `Data folder: ${dataDir}`,
    "",
  ].join("\n");
}

if (!process.env.MYTV_ELECTRON_RUNTIME) {
  const known = new Set([...Object.keys(OPTIONS), "--server", "--help", "-h"]);
  // What follows --check-certificate is its fingerprint.
  const checkAt = process.argv.indexOf(CHECK_CERTIFICATE);
  const options = checkAt === -1 ? process.argv.slice(2) : process.argv.slice(2, checkAt + 1);
  const unknown = options.find((arg) => !known.has(arg));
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
