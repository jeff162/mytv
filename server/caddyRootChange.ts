/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Noticing that Caddy's root certificate changed (the whole picture is in docs/architecture.md).
// Devices trust the root, so a new one (Caddy's data lost, Caddy reinstalled, the server moved)
// leaves every installed app unable to connect, and on the device that looks like the server being
// off. The server is the only place that can see it.
//
// - The fingerprint devices trust is kept on the `instance` row. The first one seen is stored
//   quietly; after that, a different one is a change until the user dismisses it.
// - The change is never cleared by itself: the server cannot tell when every device has the new
//   certificate, so the notice stays until the user dismisses it.
// - It is compared whenever the root is read: on each `GET /api/https`, and every minute in the
//   background, because Caddy may make its authority after the server starts and a household's own
//   Caddy can lose its data while MyTV runs. The log reports a change once per process, so each
//   startup repeats it while it stands.

import { caddyLink } from "./bundledCaddy";
import { readRootCertificate, type RootCertificate } from "./caddyLink";
import { DATA_DIR, db } from "./db";
import { getInstanceId } from "./instance";

const WATCH_INTERVAL_MS = 60_000;

export type CaddyRoot = { certificate: RootCertificate; changed: boolean };

// The fingerprint whose change the log last reported.
let reported: string | null = null;

export function rememberedCaddyRoot(): string | null {
  getInstanceId(); // makes the row
  const row = db.prepare("SELECT caddyRootSha256 FROM instance WHERE singleton = 1").get() as {
    caddyRootSha256: string | null;
  };
  return row.caddyRootSha256;
}

/** Whether `value` is a SHA-256 fingerprint as Node writes one, the form remembered. */
export function isCaddyRootFingerprint(value: unknown): value is string {
  return typeof value === "string" && /^[0-9A-F]{2}(:[0-9A-F]{2}){31}$/.test(value);
}

export function rememberCaddyRoot(sha256: string): void {
  getInstanceId();
  db.prepare("UPDATE instance SET caddyRootSha256 = ? WHERE singleton = 1").run(sha256);
}

/** Whether `sha256` is a change from the remembered root, storing it if none is remembered yet. */
export function isCaddyRootChange(sha256: string): boolean {
  getInstanceId();
  db.prepare(
    "UPDATE instance SET caddyRootSha256 = ? WHERE singleton = 1 AND caddyRootSha256 IS NULL",
  ).run(sha256);
  const remembered = rememberedCaddyRoot();
  if (remembered === sha256) return false;
  if (reported !== sha256) {
    reported = sha256;
    console.warn(
      `⚠️ Caddy has a new certificate authority (SHA-256 ${sha256}), not the one devices were given (${remembered}). ` +
        "Devices that trusted the old one cannot connect until they install the new certificate, from the QR code in Settings. " +
        "That is expected after the server was moved to another machine or reinstalled, or its data was lost. " +
        "If it is unexpected, investigate before installing it on any device. Dismiss the notice in the desktop app's window or the web app's Settings.",
    );
  }
  return true;
}

// Null when the bundled Caddy's admin interface cannot be placed, in which case it was not started.
export async function readCaddyRoot(): Promise<CaddyRoot | null> {
  let certificate: RootCertificate | null;
  try {
    certificate = await readRootCertificate(caddyLink(DATA_DIR));
  } catch {
    return null;
  }
  return certificate && { certificate, changed: isCaddyRootChange(certificate.sha256) };
}

export function watchCaddyRoot(): void {
  const check = () => void readCaddyRoot();
  check();
  setInterval(check, WATCH_INTERVAL_MS).unref();
}
