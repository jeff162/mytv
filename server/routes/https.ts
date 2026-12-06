/*
 * SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
 * SPDX-FileCopyrightText: 2026 Jeffrey Orlin
 */

// Caddy's root certificate and the Flutter build's HTTPS address, for setting up devices
// (server/caddyLink.ts). The browser cannot reach Caddy's admin interface, so the server asks it
// and passes the answers on.

import { Router } from "express";

import { caddyAdminAddress } from "../bundledCaddy";
import { readHttpsSettings, type CaddyAdminAddress } from "../caddy";
import { flutterWebUrl, readRootCertificate } from "../caddyLink";
import { DATA_DIR } from "../db";

const router = Router();

// Null when the bundled Caddy's admin interface cannot be placed, in which case it was not started.
function admin(): CaddyAdminAddress | null {
  try {
    return caddyAdminAddress(DATA_DIR);
  } catch {
    return null;
  }
}

// Null when a setting is malformed, which the log already reports where Caddy is started.
async function flutterWebAddress(address: CaddyAdminAddress): Promise<string | null> {
  try {
    return await flutterWebUrl(address, readHttpsSettings());
  } catch {
    return null;
  }
}

router.get("/api/https", async (_req, res) => {
  const address = admin();
  const [certificate, flutterWeb] = address
    ? await Promise.all([readRootCertificate(address), flutterWebAddress(address)])
    : [null, null];
  res.set("Cache-Control", "no-store").json({
    certificate: certificate && {
      name: certificate.name,
      sha256: certificate.sha256,
      sha1: certificate.sha1,
      expires: certificate.expires.toISOString(),
    },
    flutterWebAddress: flutterWeb,
  });
});

router.get("/api/https/caddy-root-certificate", async (_req, res) => {
  const address = admin();
  const certificate = address && (await readRootCertificate(address));
  if (!certificate) {
    return res.status(404).json({ error: "This server's Caddy has no certificate authority." });
  }
  res
    .set("Cache-Control", "no-store")
    .attachment("root-certificate.crt")
    .type("application/x-x509-ca-cert")
    .send(Buffer.from(certificate.pem));
});

export default router;
